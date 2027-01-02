import 'dart:async';
import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/src/data/busy_intervals.dart';
import 'package:dayspark_server/server.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:test/test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

Uri _uri(String path) => Uri.parse('http://localhost$path');

String iso(DateTime dt) => dt.toUtc().toIso8601String();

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

Future<Map<String, String>> _register(AppServer app, String email) async {
  final response = await _request(
    app.handler,
    'POST',
    '/auth/register',
    body: {'email': email, 'password': 'password123'},
  );
  expect(response.statusCode, 201, reason: 'register must succeed');
  final body = await _json(response);
  return {
    'userId': body['userId'] as String,
    'token': body['accessToken'] as String,
  };
}

Future<Map<String, dynamic>> _callTool(
  AppServer app,
  String token,
  String name,
  Map<String, Object?> args,
) async {
  final response = await _request(
    app.handler,
    'POST',
    '/mcp',
    token: token,
    body: {
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {'name': name, 'arguments': args},
    },
  );
  final text = await response.readAsString();
  expect(response.statusCode, 200, reason: text);
  final body = jsonDecode(text) as Map<String, dynamic>;
  expect(body['error'], isNull, reason: text);
  return body['result'] as Map<String, dynamic>;
}

Future<Map<String, dynamic>> _toolData(
  AppServer app,
  String token,
  String name,
  Map<String, Object?> args,
) async {
  final result = await _callTool(app, token, name, args);
  expect(result['isError'], isNot(true), reason: '${result['content']}');
  final text = (result['content'] as List).first['text'] as String;
  return jsonDecode(text) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> _toolError(
  AppServer app,
  String token,
  String name,
  Map<String, Object?> args,
) async {
  final result = await _callTool(app, token, name, args);
  expect(
    result['isError'],
    true,
    reason: 'expected isError for $name ${result['content']}',
  );
  final text = (result['content'] as List).first['text'] as String;
  final payload = jsonDecode(text) as Map<String, dynamic>;
  expect(payload['code'], isA<String>(), reason: text);
  expect(payload['message'], isA<String>(), reason: text);
  expect(payload['hint'], isA<String>(), reason: text);
  expect((payload['hint'] as String).isNotEmpty, isTrue, reason: text);
  expect((result['content'] as List).first['type'], 'text');
  return payload;
}

Future<Map<String, dynamic>> _callToolInSpace(
  AppServer app,
  String token,
  String space,
  String name,
  Map<String, Object?> args,
) async {
  final response = await app.handler(
    Request(
      'POST',
      _uri('/mcp'),
      headers: {
        'content-type': 'application/json',
        'authorization': 'Bearer $token',
        'x-dayspark-space': space,
      },
      body: jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {'name': name, 'arguments': args},
      }),
    ),
  );
  final text = await response.readAsString();
  expect(response.statusCode, 200, reason: text);
  final body = jsonDecode(text) as Map<String, dynamic>;
  expect(body['error'], isNull, reason: text);
  return body['result'] as Map<String, dynamic>;
}

Future<Map<String, dynamic>> _toolDataInSpace(
  AppServer app,
  String token,
  String space,
  String name,
  Map<String, Object?> args,
) async {
  final result = await _callToolInSpace(app, token, space, name, args);
  expect(result['isError'], isNot(true), reason: '${result['content']}');
  final text = (result['content'] as List).first['text'] as String;
  return jsonDecode(text) as Map<String, dynamic>;
}

Future<Map<String, dynamic>> _toolErrorInSpace(
  AppServer app,
  String token,
  String space,
  String name,
  Map<String, Object?> args,
) async {
  final result = await _callToolInSpace(app, token, space, name, args);
  expect(
    result['isError'],
    true,
    reason: 'expected isError for $name ${result['content']}',
  );
  final text = (result['content'] as List).first['text'] as String;
  return jsonDecode(text) as Map<String, dynamic>;
}

Future<void> _seed(
  AppServer app,
  String userId,
  String id, {
  required RecordType type,
  required Map<String, Object?> fields,
  int? baseRev,
}) async {
  final result = await applyInternalOp(
    db: app.db,
    userId: userId,
    op: PushOp(
      opId: 'seed-$id-${baseRev ?? 0}',
      op: OpType.upsert,
      recordId: id,
      type: type,
      fields: fields,
      baseRev: baseRev,
    ),
    notify: (userId, seq) {},
  );
  expect(
    result.status,
    OpStatus.applied,
    reason: 'seed $id must apply: ${result.code}',
  );
}

Future<RecordRow?> _row(AppServer app, String userId, String id) {
  return (app.db.select(
    app.db.records,
  )..where((t) => t.userId.equals(userId) & t.id.equals(id))).getSingleOrNull();
}

Future<List<String>> _liveIds(
  AppDatabase db, {
  required String userId,
  RecordType? type,
  bool trashedOnly = false,
}) async {
  final page = await queryRecords(
    db,
    userId: userId,
    type: type,
    trashedOnly: trashedOnly,
    limit: recordQueryMaxLimit,
  );
  return page.records.map((r) => r.id).toList();
}

class _SseFeed {
  _SseFeed(Response response) {
    _subscription = response.read().listen(
      (chunk) {
        _buffer.write(utf8.decode(chunk));
      },
      onError: (Object error) {
        _error = error;
      },
    );
  }

  final StringBuffer _buffer = StringBuffer();
  StreamSubscription<List<int>>? _subscription;
  Object? _error;

  String get raw => _buffer.toString();

  Future<void> waitForData(
    String payload, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (!raw.contains('data: $payload\n\n')) {
      if (_error != null) {
        fail('stream failed: $_error');
      }
      if (DateTime.now().isAfter(deadline)) {
        fail('timed out waiting for $payload; received: $raw');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> cancel() async {
    await _subscription?.cancel();
  }
}

void main() {
  late AppServer app;
  late String token;
  late String userId;

  setUp(() async {
    app = AppServer(
      const Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        allowOpenRegister: true,
      ),
    );
    final account = await _register(app, 'mcp-tools@example.com');
    token = account['token']!;
    userId = account['userId']!;
  });

  tearDown(() async {
    await app.close();
  });

  DateTime now() => DateTime.now().toUtc();

  group('get_events', () {
    test(
      'returns window instances with rrule expansion and skips out-of-window rows',
      () async {
        final start = now().add(const Duration(hours: 2));
        await _seed(
          app,
          userId,
          'ev-standup',
          type: RecordType.event,
          fields: {
            'summary': 'Standup',
            'description': 'daily sync',
            'startDt': iso(start),
            'endDt': iso(start.add(const Duration(hours: 1))),
            'isAllDay': false,
            'location': null,
            'rrule': null,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'ev-old',
          type: RecordType.event,
          fields: {
            'summary': 'Ancient',
            'startDt': iso(now().subtract(const Duration(days: 40))),
            'endDt': iso(now().subtract(const Duration(days: 40, hours: -1))),
            'isAllDay': false,
            'rrule': null,
            'deletedAt': null,
          },
        );
        final dailyStart = now().add(const Duration(days: 1));
        await _seed(
          app,
          userId,
          'ev-daily',
          type: RecordType.event,
          fields: {
            'summary': 'Daily stretch',
            'startDt': iso(dailyStart),
            'endDt': iso(dailyStart.add(const Duration(minutes: 30))),
            'isAllDay': false,
            'rrule': 'RRULE:FREQ=DAILY',
            'deletedAt': null,
          },
        );

        final data = await _toolData(app, token, 'get_events', {
          'from': iso(now()),
          'to': iso(now().add(const Duration(days: 7))),
          'limit': 50,
        });
        final events = data['events'] as List;
        final ids = events.map((e) => e['event_id'] as String).toSet();
        expect(ids, contains('ev-standup'));
        expect(ids, contains('ev-daily'));
        expect(ids, isNot(contains('ev-old')));
        expect(
          events.length,
          greaterThanOrEqualTo(7),
          reason: 'daily series expands inside a 7-day window',
        );
        final daily = events.where((e) => e['event_id'] == 'ev-daily').toList();
        expect(daily.length, greaterThanOrEqualTo(6));
        final first = daily.first as Map<String, dynamic>;
        expect(first['title'], 'Daily stretch');
        expect(first['start'], matches(RegExp(r'\.\d{6}Z$')));
        expect(data['window'], isA<Map>());

        final starts = daily
            .map((e) => DateTime.parse(e['start'] as String))
            .toList();
        for (var i = 1; i < starts.length; i++) {
          expect(
            starts[i].difference(starts[i - 1]),
            const Duration(days: 1),
            reason: 'DAILY expansion is one instance per day',
          );
        }
      },
    );

    test('rejects a naive datetime with a timezone hint', () async {
      final payload = await _toolError(app, token, 'get_events', {
        'from': '2026-09-23T10:00:00',
        'to': '2026-09-30T10:00:00',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('timezone offset or Z'));
    });

    test(
      'rejects windows longer than 366 days with WINDOW_TOO_LARGE',
      () async {
        final payload = await _toolError(app, token, 'get_events', {
          'from': iso(now()),
          'to': iso(now().add(const Duration(days: 400))),
        });
        expect(payload['code'], 'WINDOW_TOO_LARGE');
        expect(payload['hint'], contains('366'));
      },
    );

    test('WINDOW_TOO_LARGE hint narrows the window without promising '
        'cursor paging', () async {
      final payload = await _toolError(app, token, 'get_events', {
        'from': iso(now()),
        'to': iso(now().add(const Duration(days: 400))),
      });
      expect(payload['hint'], contains('Narrow the window'));
      expect(payload['hint'], contains('lower the limit'));
      expect(payload['hint'], isNot(contains('cursor')));
    });

    test('rejects an invalid IANA timezone', () async {
      final payload = await _toolError(app, token, 'get_events', {
        'timezone': 'Mars/Olympus_Mons',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('IANA'));
    });
  });

  group('get_event', () {
    test('returns a single event', () async {
      await _seed(
        app,
        userId,
        'ev-one',
        type: RecordType.event,
        fields: {
          'summary': 'Dentist',
          'startDt': iso(now().add(const Duration(days: 1))),
          'endDt': iso(now().add(const Duration(days: 1, hours: 1))),
          'isAllDay': false,
          'rrule': null,
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'get_event', {
        'event_id': 'ev-one',
      });
      final event = data['event'] as Map<String, dynamic>;
      expect(event['event_id'], 'ev-one');
      expect(event['title'], 'Dentist');
      expect(event['trashed'], false);
      expect(event['start'], matches(RegExp(r'Z$')));
    });

    test(
      'missing event reports EVENT_NOT_FOUND steering to get_events',
      () async {
        final payload = await _toolError(app, token, 'get_event', {
          'event_id': 'nope',
        });
        expect(payload['code'], 'EVENT_NOT_FOUND');
        expect(payload['hint'], contains('get_events'));
      },
    );
  });

  group('list_tasks', () {
    test(
      'filter=today returns only tasks due today (UTC day bucket)',
      () async {
        await _seed(
          app,
          userId,
          'td-today',
          type: RecordType.todo,
          fields: {
            'summary': 'due now',
            'dueDate': iso(now()),
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'td-later',
          type: RecordType.todo,
          fields: {
            'summary': 'due later',
            'dueDate': iso(now().add(const Duration(hours: 36))),
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'td-nodue',
          type: RecordType.todo,
          fields: {
            'summary': 'no due',
            'dueDate': null,
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );

        final data = await _toolData(app, token, 'list_tasks', {
          'filter': 'today',
        });
        final tasks = data['tasks'] as List;
        expect(tasks.map((t) => t['task_id']), ['td-today']);
        expect(data['has_more'], false);
        expect(data['next_cursor'], isNull);
      },
    );

    test(
      'timezone moves the today bucket to the local day; default stays UTC',
      () async {
        tzdata.initializeTimeZones();
        final shanghai = tz.getLocation('Asia/Shanghai');
        final utcNow = now();
        final localNow = tz.TZDateTime.from(utcNow, shanghai);
        final utcDayStart = DateTime.utc(utcNow.year, utcNow.month, utcNow.day);
        final localDayStartUtc = tz.TZDateTime(
          shanghai,
          localNow.year,
          localNow.month,
          localNow.day,
        ).toUtc();
        // Shanghai is UTC+8. `localOnly` falls in Shanghai's local today but
        // outside the UTC day bucket; `utcOnly` falls in the UTC day bucket
        // but outside Shanghai's local today.
        final localOnly = utcNow.hour >= 16
            ? localDayStartUtc.add(const Duration(hours: 12))
            : localDayStartUtc.add(const Duration(hours: 4));
        final utcOnly = utcNow.hour >= 16
            ? utcDayStart.add(const Duration(hours: 4))
            : utcDayStart.add(const Duration(hours: 20));

        await _seed(
          app,
          userId,
          'td-local-only',
          type: RecordType.todo,
          fields: {
            'summary': 'local day only',
            'dueDate': iso(localOnly),
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'td-utc-only',
          type: RecordType.todo,
          fields: {
            'summary': 'utc day only',
            'dueDate': iso(utcOnly),
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );

        final shanghaiData = await _toolData(app, token, 'list_tasks', {
          'filter': 'today',
          'timezone': 'Asia/Shanghai',
        });
        expect(
          (shanghaiData['tasks'] as List).map((t) => t['task_id']),
          ['td-local-only'],
        );

        final utcData = await _toolData(app, token, 'list_tasks', {
          'filter': 'today',
        });
        expect(
          (utcData['tasks'] as List).map((t) => t['task_id']),
          ['td-utc-only'],
        );
      },
    );

    test('rejects an invalid IANA timezone', () async {
      final payload = await _toolError(app, token, 'list_tasks', {
        'filter': 'today',
        'timezone': 'Mars/Olympus_Mons',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('Asia/Shanghai'));
    });

    test('filter=inbox returns only tasks without a due date', () async {
      await _seed(
        app,
        userId,
        'td-inbox',
        type: RecordType.todo,
        fields: {
          'summary': 'floating',
          'dueDate': null,
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
        },
      );
      await _seed(
        app,
        userId,
        'td-dated',
        type: RecordType.todo,
        fields: {
          'summary': 'dated',
          'dueDate': iso(now().add(const Duration(days: 2))),
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
        },
      );
      final data = await _toolData(app, token, 'list_tasks', {
        'filter': 'inbox',
        'status': 'open',
      });
      expect((data['tasks'] as List).map((t) => t['task_id']), ['td-inbox']);
    });

    test('rejects an unknown status filter value with a hint', () async {
      final payload = await _toolError(app, token, 'list_tasks', {
        'status': 'wandering',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], isNotEmpty);
    });
  });

  group('get_task', () {
    test('returns a single task', () async {
      await _seed(
        app,
        userId,
        'td-one',
        type: RecordType.todo,
        fields: {
          'summary': 'Buy milk',
          'dueDate': iso(now().add(const Duration(hours: 3))),
          'priority': 2,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'get_task', {
        'task_id': 'td-one',
      });
      final task = data['task'] as Map<String, dynamic>;
      expect(task['task_id'], 'td-one');
      expect(task['title'], 'Buy milk');
      expect(task['priority'], 2);
      expect(task['due'], matches(RegExp(r'Z$')));
    });

    test(
      'missing task reports TASK_NOT_FOUND steering to list_tasks',
      () async {
        final payload = await _toolError(app, token, 'get_task', {
          'task_id': 'ghost',
        });
        expect(payload['code'], 'TASK_NOT_FOUND');
        expect(payload['hint'], contains('list_tasks'));
      },
    );
  });

  group('search', () {
    test('matches summaries across kinds with a kind filter', () async {
      await _seed(
        app,
        userId,
        'ev-dentist',
        type: RecordType.event,
        fields: {
          'summary': 'Dentist visit',
          'startDt': iso(now().add(const Duration(days: 3))),
          'endDt': iso(now().add(const Duration(days: 3, hours: 1))),
          'isAllDay': false,
          'rrule': null,
          'deletedAt': null,
        },
      );
      await _seed(
        app,
        userId,
        'td-dentist',
        type: RecordType.todo,
        fields: {
          'summary': 'dentist follow-up',
          'dueDate': null,
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
        },
      );

      final all = await _toolData(app, token, 'search', {'query': 'dentist'});
      expect((all['results'] as List).length, 2);

      final eventsOnly = await _toolData(app, token, 'search', {
        'query': 'dentist',
        'kind': 'event',
      });
      final results = eventsOnly['results'] as List;
      expect(results, hasLength(1));
      expect(results.first['kind'], 'event');
      expect(results.first['event_id'], 'ev-dentist');
      expect(results.first['title'], 'Dentist visit');
    });

    test('rejects an empty query', () async {
      final payload = await _toolError(app, token, 'search', {'query': '   '});
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('query'));
    });
  });

  group('find_free_time', () {
    final busyStart = DateTime.utc(2030, 1, 7, 10);
    final busyEnd = busyStart.add(const Duration(hours: 1));

    Future<List<DateTime>> slotStarts({
      required DateTime from,
      required DateTime to,
      int durationMinutes = 60,
    }) async {
      final data = await _toolData(app, token, 'find_free_time', {
        'from': iso(from),
        'to': iso(to),
        'duration_minutes': durationMinutes,
        'timezone': 'UTC',
        'working_hours_start': '09:00',
        'working_hours_end': '12:00',
        'working_days': ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'],
      });
      return (data['slots'] as List)
          .map((slot) => DateTime.parse((slot as Map)['start'] as String))
          .toList();
    }

    Future<bool> allocationBlocks({
      required String todoId,
      String allocationState = 'active',
      String? allocationStartAt,
      String? allocationEndAt,
      String? occurrenceId,
      Map<String, Object?> todoFields = const {},
      bool unresolved = false,
      bool allocationTombstone = false,
      bool parentTombstone = false,
      bool forceActive = false,
    }) async {
      if (!unresolved) {
        await _seed(
          app,
          userId,
          todoId,
          type: RecordType.todo,
          fields: {
            'summary': 'Busy time parent',
            'status': 'NEEDS-ACTION',
            'deletedAt': null,
            'completedAt': null,
            ...todoFields,
          },
        );
      }
      await _seed(
        app,
        userId,
        'allocation-$todoId',
        type: RecordType.taskAllocation,
        fields: {
          'todoSyncId': todoId,
          'occurrenceId': occurrenceId,
          'startAt': allocationStartAt ?? iso(busyStart),
          'endAt': allocationEndAt ?? iso(busyEnd),
          'state': allocationState,
          'createdAt': iso(busyStart.subtract(const Duration(days: 1))),
          'updatedAt': iso(busyStart.subtract(const Duration(days: 1))),
        },
      );
      if (forceActive) {
        final row = (await _row(app, userId, 'allocation-$todoId'))!;
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>
          ..['state'] = 'active';
        await (app.db.update(app.db.records)..where(
              (record) =>
                  record.userId.equals(userId) & record.id.equals(row.id),
            ))
            .write(row.copyWith(payloadJson: jsonEncode(payload)));
      }
      if (allocationTombstone) {
        final row = (await _row(app, userId, 'allocation-$todoId'))!;
        await (app.db.update(app.db.records)..where(
              (record) =>
                  record.userId.equals(userId) & record.id.equals(row.id),
            ))
            .write(row.copyWith(deleted: true));
      }
      if (parentTombstone) {
        final row = (await _row(app, userId, todoId))!;
        await (app.db.update(app.db.records)..where(
              (record) =>
                  record.userId.equals(userId) & record.id.equals(row.id),
            ))
            .write(row.copyWith(deleted: true));
      }
      final intervals = await getBusyIntervals(
        app.db,
        userId: userId,
        from: busyStart,
        to: busyEnd,
      );
      return intervals.any(
        (interval) => interval.sources.any(
          (source) =>
              source.type == BusyIntervalSource.taskAllocation &&
              source.id == 'allocation-$todoId',
        ),
      );
    }

    test('returns slots inside working hours that avoid busy events', () async {
      final busyStart = now();
      final busyEnd = busyStart.add(const Duration(minutes: 30));
      await _seed(
        app,
        userId,
        'ev-busy',
        type: RecordType.event,
        fields: {
          'summary': 'Busy block',
          'startDt': iso(busyStart),
          'endDt': iso(busyEnd),
          'isAllDay': false,
          'rrule': null,
          'deletedAt': null,
        },
      );

      final data = await _toolData(app, token, 'find_free_time', {
        'from': iso(now()),
        'to': iso(now().add(const Duration(days: 2))),
        'duration_minutes': 60,
        'timezone': 'Asia/Shanghai',
        'working_hours_start': '09:00',
        'working_hours_end': '18:00',
        'working_days': ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'],
      });
      final slots = data['slots'] as List;
      expect(slots, isNotEmpty);
      expect(slots.length, lessThanOrEqualTo(10));

      for (final raw in slots) {
        final slot = raw as Map<String, dynamic>;
        final start = DateTime.parse(slot['start'] as String);
        final end = DateTime.parse(slot['end'] as String);
        expect(end.difference(start), const Duration(minutes: 60));
        expect(start.isBefore(end), isTrue);
        final overlapsBusy = start.isBefore(busyEnd) && end.isAfter(busyStart);
        expect(overlapsBusy, isFalse, reason: 'slot must avoid busy events');
      }
      final starts = slots
          .map((s) => DateTime.parse((s as Map)['start'] as String))
          .toList();
      for (var i = 1; i < starts.length; i++) {
        expect(
          starts[i].isAfter(starts[i - 1]),
          isTrue,
          reason: 'slots are earliest-first and non-decreasing',
        );
      }
      expect(data['timezone'], 'Asia/Shanghai');
    });

    test(
      'active_parent_active: allocation excludes its time from free slots',
      () async {
        expect(await allocationBlocks(todoId: 'todo-active'), isTrue);
      },
    );

    test(
      'offset allocation crossing local date still blocks its UTC instant',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-offset-allocation',
            allocationStartAt: '2030-01-06T20:00:00-14:00',
            allocationEndAt: '2030-01-06T21:00:00-14:00',
          ),
          isTrue,
        );
      },
    );

    test('cancelled_allocation: cancelled allocation does not block', () async {
      expect(
        await allocationBlocks(
          todoId: 'todo-cancelled-allocation',
          allocationState: 'cancelledByUser',
        ),
        isFalse,
      );
    });

    test('cancelled parent Todo does not make its allocation busy', () async {
      expect(
        await allocationBlocks(
          todoId: 'todo-cancelled-parent',
          todoFields: {'status': 'CANCELLED'},
        ),
        isFalse,
      );
    });

    test(
      'invalidated_allocation: completed allocation does not block',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-invalidated-allocation',
            allocationState: 'invalidatedByCompletion',
          ),
          isFalse,
        );
      },
    );

    test(
      'unresolved_parent: allocation without its Todo does not block',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-not-yet-synced',
            unresolved: true,
          ),
          isFalse,
        );
      },
    );

    test(
      'soft_deleted_parent: trashed Todo allocation does not block',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-soft-deleted',
            todoFields: {'deletedAt': iso(busyStart)},
          ),
          isFalse,
        );
      },
    );

    test('restored parent: original active allocation blocks again', () async {
      expect(
        await allocationBlocks(
          todoId: 'todo-restored',
          todoFields: {'deletedAt': iso(busyStart)},
        ),
        isFalse,
      );
      final row = (await _row(app, userId, 'todo-restored'))!;
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>
        ..['deletedAt'] = null;
      await (app.db.update(app.db.records)..where(
            (record) => record.userId.equals(userId) & record.id.equals(row.id),
          ))
          .write(row.copyWith(payloadJson: jsonEncode(payload)));
      final starts = await slotStarts(
        from: DateTime.utc(2030, 1, 7, 9),
        to: DateTime.utc(2030, 1, 7, 12),
      );
      expect(starts, isNot(contains(busyStart)));
    });

    test(
      'completed_before_start: defensive filter rejects illegal active row',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-completed-before-start',
            todoFields: {
              'status': 'COMPLETED',
              'completedAt': iso(
                busyStart.subtract(const Duration(minutes: 1)),
              ),
            },
            forceActive: true,
          ),
          isFalse,
        );
      },
    );

    test(
      'completed_during_block: active allocation remains busy to end',
      () async {
        expect(
          await allocationBlocks(
            todoId: 'todo-completed-during-block',
            todoFields: {
              'status': 'COMPLETED',
              'completedAt': iso(busyStart.add(const Duration(minutes: 30))),
            },
          ),
          isTrue,
        );
      },
    );

    test(
      'unknownLegacy recurring Todo rejects an unbound allocation',
      () async {
        await expectLater(
          allocationBlocks(
            todoId: 'todo-repeating',
            todoFields: {'rrule': 'RRULE:FREQ=DAILY'},
          ),
          throwsA(isA<TestFailure>()),
        );
      },
    );

    test(
      'valid and orphan occurrence allocations retain defensive busy time',
      () async {
        final series = <String, Object?>{
          'rrule': 'FREQ=DAILY;COUNT=3',
          'recurrenceSpec': {
            'anchor': {
              'source': 'start',
              'valueType': 'dateTime',
              'value': '2030-01-07T10:00:00',
            },
            'timeZone': 'UTC',
            'rrule': 'FREQ=DAILY;COUNT=3',
          },
          'recurrenceRevision': 1,
          'recurrenceLegacyState': 'knownZoned',
        };
        const occurrenceId = 'v1:DT:2030-01-07T10:00:00@UTC';
        expect(
          await allocationBlocks(
            todoId: 'todo-valid-occurrence',
            todoFields: series,
            occurrenceId: occurrenceId,
          ),
          isTrue,
        );

        await _seed(
          app,
          userId,
          'todo-orphan-occurrence',
          type: RecordType.todo,
          fields: {
            'summary': 'Orphan series',
            'status': 'NEEDS-ACTION',
            'deletedAt': null,
            ...series,
          },
        );
        await _seed(
          app,
          userId,
          'allocation-todo-orphan-occurrence',
          type: RecordType.taskAllocation,
          fields: {
            'todoSyncId': 'todo-orphan-occurrence',
            'occurrenceId': occurrenceId,
            'startAt': iso(busyStart),
            'endAt': iso(busyEnd),
            'state': 'active',
            'createdAt': iso(busyStart.subtract(const Duration(days: 1))),
            'updatedAt': iso(busyStart.subtract(const Duration(days: 1))),
          },
        );
        final seriesRow = (await _row(app, userId, 'todo-orphan-occurrence'))!;
        final changed =
            jsonDecode(seriesRow.payloadJson) as Map<String, dynamic>
              ..['rrule'] = 'FREQ=WEEKLY;BYDAY=TU;COUNT=3'
              ..['recurrenceSpec'] = {
                'anchor': {
                  'source': 'start',
                  'valueType': 'dateTime',
                  'value': '2030-01-07T10:00:00',
                },
                'timeZone': 'UTC',
                'rrule': 'FREQ=WEEKLY;BYDAY=TU;COUNT=3',
              }
              ..['recurrenceRevision'] = 2;
        await (app.db.update(app.db.records)..where(
              (row) =>
                  row.userId.equals(userId) &
                  row.id.equals('todo-orphan-occurrence'),
            ))
            .write(seriesRow.copyWith(payloadJson: jsonEncode(changed)));
        final orphanIntervals = await getBusyIntervals(
          app.db,
          userId: userId,
          from: busyStart,
          to: busyEnd,
        );
        expect(
          orphanIntervals.any(
            (interval) => interval.sources.any(
              (source) => source.id == 'allocation-todo-orphan-occurrence',
            ),
          ),
          isTrue,
        );
        expect(
          await allocationBlocks(
            todoId: 'todo-cancelled-orphan',
            todoFields: series,
            occurrenceId: occurrenceId,
            allocationState: 'cancelledByUser',
          ),
          isFalse,
        );
        expect(
          await allocationBlocks(
            todoId: 'todo-invalidated-orphan',
            todoFields: series,
            occurrenceId: occurrenceId,
            allocationState: 'invalidatedByCompletion',
          ),
          isFalse,
        );
      },
    );

    test(
      'busy time completion is isolated to the matching occurrence',
      () async {
        final series = <String, Object?>{
          'summary': 'Series',
          'status': 'NEEDS-ACTION',
          'deletedAt': null,
          'rrule': 'FREQ=DAILY;COUNT=2',
          'recurrenceSpec': {
            'anchor': {
              'source': 'start',
              'valueType': 'dateTime',
              'value': '2030-01-07T10:00:00',
            },
            'timeZone': 'UTC',
            'rrule': 'FREQ=DAILY;COUNT=2',
          },
          'recurrenceRevision': 1,
          'recurrenceLegacyState': 'knownZoned',
        };
        const first = 'v1:DT:2030-01-07T10:00:00@UTC';
        const second = 'v1:DT:2030-01-08T10:00:00@UTC';
        await _seed(
          app,
          userId,
          'todo-instance-busy',
          type: RecordType.todo,
          fields: series,
        );
        for (final allocation in [
          ('instance-allocation-a', first, DateTime.utc(2030, 1, 7, 10)),
          ('instance-allocation-b', second, DateTime.utc(2030, 1, 7, 10, 30)),
        ]) {
          await _seed(
            app,
            userId,
            allocation.$1,
            type: RecordType.taskAllocation,
            fields: {
              'todoSyncId': 'todo-instance-busy',
              'occurrenceId': allocation.$2,
              'startAt': iso(allocation.$3),
              'endAt': iso(allocation.$3.add(const Duration(minutes: 30))),
              'state': 'active',
              'createdAt': iso(allocation.$3),
              'updatedAt': iso(allocation.$3),
            },
          );
        }
        final completedAt = DateTime.utc(2030, 1, 7, 9);
        final state = TaskInstanceStatePayload(
          todoSyncId: 'todo-instance-busy',
          occurrenceId: first,
          status: 'completed',
          completedAt: completedAt,
          updatedAt: completedAt,
        );
        await _seed(
          app,
          userId,
          taskInstanceStateRecordId('todo-instance-busy', first),
          type: RecordType.taskInstanceState,
          fields: state.toJson(),
        );
        final intervals = await getBusyIntervals(
          app.db,
          userId: userId,
          from: DateTime.utc(2030, 1, 7, 10),
          to: DateTime.utc(2030, 1, 7, 11),
        );
        final sources = intervals
            .expand((interval) => interval.sources)
            .toList();
        expect(
          sources.any((source) => source.id == 'instance-allocation-a'),
          isFalse,
        );
        expect(
          sources.any((source) => source.id == 'instance-allocation-b'),
          isTrue,
        );
      },
    );

    test(
      'historical_block: completed Todo keeps a past allocation busy in history',
      () async {
        final historicalStart = DateTime.utc(2030, 1, 7, 10);
        await _seed(
          app,
          userId,
          'todo-history',
          type: RecordType.todo,
          fields: {
            'summary': 'Historical Todo',
            'status': 'COMPLETED',
            'completedAt': iso(historicalStart.add(const Duration(hours: 2))),
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'allocation-history',
          type: RecordType.taskAllocation,
          fields: {
            'todoSyncId': 'todo-history',
            'occurrenceId': null,
            'startAt': iso(historicalStart),
            'endAt': iso(historicalStart.add(const Duration(hours: 1))),
            'state': 'active',
            'createdAt': iso(historicalStart.subtract(const Duration(days: 1))),
            'updatedAt': iso(historicalStart.subtract(const Duration(days: 1))),
          },
        );
        final starts = await slotStarts(
          from: DateTime.utc(2030, 1, 7, 9),
          to: DateTime.utc(2030, 1, 7, 12),
        );
        expect(starts, contains(historicalStart.add(const Duration(hours: 1))));
      },
    );

    test('tombstoned allocation or parent does not block', () async {
      expect(
        await allocationBlocks(
          todoId: 'todo-parent-tombstone',
          parentTombstone: true,
        ),
        isFalse,
      );
      expect(
        await allocationBlocks(
          todoId: 'todo-allocation-tombstone',
          allocationTombstone: true,
        ),
        isFalse,
      );
    });

    test('dueDate-only Todo does not block free time', () async {
      await _seed(
        app,
        userId,
        'todo-due-only',
        type: RecordType.todo,
        fields: {
          'summary': 'Deadline only',
          'status': 'NEEDS-ACTION',
          'dueDate': iso(busyStart),
          'deletedAt': null,
        },
      );
      final starts = await slotStarts(
        from: DateTime.utc(2030, 1, 7, 9),
        to: DateTime.utc(2030, 1, 7, 12),
      );
      expect(starts, isNot(contains(busyEnd)));
    });

    test(
      'busy projection clips and merges cross-source nested adjacent intervals',
      () async {
        await _seed(
          app,
          userId,
          'ev-projection',
          type: RecordType.event,
          fields: {
            'summary': 'Event overlap',
            'startDt': iso(busyStart.subtract(const Duration(hours: 1))),
            'endDt': iso(busyEnd),
            'isAllDay': false,
            'rrule': null,
            'deletedAt': null,
          },
        );

        Future<void> seedAllocation(
          String id,
          DateTime start,
          DateTime end,
        ) async {
          await _seed(
            app,
            userId,
            'todo-$id',
            type: RecordType.todo,
            fields: {
              'summary': 'Todo $id',
              'status': 'NEEDS-ACTION',
              'deletedAt': null,
            },
          );
          await _seed(
            app,
            userId,
            'allocation-$id',
            type: RecordType.taskAllocation,
            fields: {
              'todoSyncId': 'todo-$id',
              'occurrenceId': null,
              'startAt': iso(start),
              'endAt': iso(end),
              'state': 'active',
              'createdAt': iso(start.subtract(const Duration(days: 1))),
              'updatedAt': iso(start.subtract(const Duration(days: 1))),
            },
          );
        }

        await seedAllocation(
          'overlap',
          busyStart.add(const Duration(minutes: 30)),
          busyEnd.add(const Duration(hours: 1)),
        );
        await seedAllocation(
          'nested',
          busyStart.add(const Duration(minutes: 40)),
          busyStart.add(const Duration(minutes: 50)),
        );
        await seedAllocation(
          'adjacent',
          busyEnd.add(const Duration(hours: 1)),
          busyEnd.add(const Duration(hours: 2)),
        );
        await seedAllocation(
          'touches-window-start',
          busyStart.subtract(const Duration(hours: 2)),
          busyStart.subtract(const Duration(minutes: 15)),
        );
        await seedAllocation(
          'touches-window-end',
          busyEnd.add(const Duration(hours: 1, minutes: 30)),
          busyEnd.add(const Duration(hours: 2)),
        );

        final intervals = await getBusyIntervals(
          app.db,
          userId: userId,
          from: busyStart.subtract(const Duration(minutes: 15)),
          to: busyEnd.add(const Duration(hours: 1, minutes: 30)),
        );
        expect(intervals, hasLength(1));
        expect(
          intervals.single.startAt,
          busyStart.subtract(const Duration(minutes: 15)),
        );
        expect(
          intervals.single.endAt,
          busyEnd.add(const Duration(hours: 1, minutes: 30)),
        );
        expect(intervals.single.sources, hasLength(4));
        expect(intervals.single.sources.map((source) => source.type).toSet(), {
          BusyIntervalSource.event,
          BusyIntervalSource.taskAllocation,
        });
      },
    );

    test('rejects a duration longer than the window', () async {
      final payload = await _toolError(app, token, 'find_free_time', {
        'from': iso(now()),
        'to': iso(now().add(const Duration(hours: 2))),
        'duration_minutes': 0,
        'timezone': 'UTC',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('duration_minutes'));
    });

    test('rejects an invalid timezone', () async {
      final payload = await _toolError(app, token, 'find_free_time', {
        'from': iso(now()),
        'to': iso(now().add(const Duration(days: 1))),
        'duration_minutes': 30,
        'timezone': 'Not/A_Zone',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('IANA'));
    });
  });

  group('list_trash', () {
    test(
      'lists soft-trashed and tombstoned records but not live ones',
      () async {
        await _seed(
          app,
          userId,
          'td-live',
          type: RecordType.todo,
          fields: {'summary': 'live', 'status': 'NEEDS-ACTION'},
        );
        await _seed(
          app,
          userId,
          'td-soft',
          type: RecordType.todo,
          fields: {
            'summary': 'soft trashed',
            'status': 'NEEDS-ACTION',
            'deletedAt': iso(now().subtract(const Duration(hours: 1))),
          },
        );
        await _seed(
          app,
          userId,
          'ev-tomb',
          type: RecordType.event,
          fields: {
            'summary': 'tombstoned',
            'startDt': iso(now()),
            'endDt': iso(now().add(const Duration(hours: 1))),
            'isAllDay': false,
            'deletedAt': iso(now().subtract(const Duration(hours: 2))),
          },
        );
        final tombRow = await _row(app, userId, 'ev-tomb');
        await (app.db.update(app.db.records)
              ..where((t) => t.userId.equals(userId) & t.id.equals('ev-tomb')))
            .write(tombRow!.copyWith(deleted: true));

        final all = await _toolData(app, token, 'list_trash', {});
        final items = all['items'] as List;
        expect(items.map((i) => i['id']).toSet(), {'td-soft', 'ev-tomb'});
        final soft = items.firstWhere((i) => i['id'] == 'td-soft') as Map;
        expect(soft['trashed'], true);
        expect(soft['trashed_at'], matches(RegExp(r'Z$')));

        final eventsOnly = await _toolData(app, token, 'list_trash', {
          'kind': 'event',
        });
        expect((eventsOnly['items'] as List).map((i) => i['id']), ['ev-tomb']);
      },
    );

    test('rejects an unknown kind', () async {
      final payload = await _toolError(app, token, 'list_trash', {
        'kind': 'attachment',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], isNotEmpty);
    });
  });

  group('create_event', () {
    test('creates a canonical record readable by queryRecords', () async {
      final start = now().add(const Duration(hours: 2));
      final data = await _toolData(app, token, 'create_event', {
        'title': 'AI sync',
        'start': iso(start),
        'end': iso(start.add(const Duration(hours: 1))),
        'timezone': 'Asia/Shanghai',
        'description': 'created by AI',
        'location': 'Room 42',
      });
      final event = data['event'] as Map<String, dynamic>;
      final id = event['event_id'] as String;
      expect(id, isNotEmpty);
      expect(event['title'], 'AI sync');
      expect(event['start'], matches(RegExp(r'\.\d{6}Z$')));
      expect(data['op'], isA<Map>());
      expect((data['op'] as Map)['status'], 'applied');

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.event,
      );
      final row = page.records.singleWhere((r) => r.id == id);
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      expect(payload['summary'], 'AI sync');
      expect(payload['location'], 'Room 42');
      expect(payload['startDt'], matches(RegExp(r'\.\d{6}Z$')));
      expect(payload['endDt'], matches(RegExp(r'\.\d{6}Z$')));
      expect(payload['deletedAt'], isNull);
    });

    test('rejects a naive start datetime at the boundary', () async {
      final payload = await _toolError(app, token, 'create_event', {
        'title': 'Naive',
        'start': '2026-09-23T10:00:00',
        'end': '2026-09-23T11:00:00',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('timezone offset or Z'));
    });

    test('rejects end before start', () async {
      final payload = await _toolError(app, token, 'create_event', {
        'title': 'Backwards',
        'start': iso(now().add(const Duration(hours: 2))),
        'end': iso(now().add(const Duration(hours: 1))),
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('end'));
    });

    test(
      'rejects a bare RRULE string and asks for a structured object',
      () async {
        final payload = await _toolError(app, token, 'create_event', {
          'title': 'Recurring',
          'start': iso(now().add(const Duration(hours: 1))),
          'end': iso(now().add(const Duration(hours: 2))),
          'recurrence': 'FREQ=WEEKLY',
        });
        expect(payload['code'], 'VALIDATION');
        expect(payload['hint'], contains('structured'));
      },
    );
  });

  test(
    'AI create_event is visible to device pull and notifies the SSE hub',
    () async {
      final feedResponse = await _request(
        app.handler,
        'GET',
        '/sync/stream',
        token: token,
      );
      expect(feedResponse.statusCode, 200, reason: 'stream must open');
      final feed = _SseFeed(feedResponse);
      await feed.waitForData('{"cursor":0}');

      final start = now().add(const Duration(hours: 5));
      final data = await _toolData(app, token, 'create_event', {
        'title': 'Visible event',
        'start': iso(start),
        'end': iso(start.add(const Duration(hours: 1))),
      });
      final id = (data['event'] as Map)['event_id'] as String;

      await feed.waitForData('{"cursor":1}');

      final pullResponse = await _request(
        app.handler,
        'GET',
        '/sync/pull?cursor=0',
        token: token,
      );
      final pull = await _json(pullResponse);
      final changes = pull['changes'] as List;
      expect(changes, hasLength(1));
      final change = changes.first as Map<String, dynamic>;
      expect(change['id'], id);
      expect(change['payload']['summary'], 'Visible event');

      final page = await queryRecords(app.db, userId: userId);
      expect(page.records.map((r) => r.id), contains(id));
      await feed.cancel();
    },
  );

  test(
    'list_task_occurrences exposes canonical ids for exact completion and reopen',
    () async {
      const taskId = 'recurring-readable';
      await _seed(
        app,
        userId,
        taskId,
        type: RecordType.todo,
        fields: {
          'summary': 'Dose',
          'status': 'NEEDS-ACTION',
          'rrule': 'FREQ=DAILY;COUNT=3',
          'recurrenceSpec': {
            'anchor': {
              'source': 'start',
              'valueType': 'dateTime',
              'value': '2035-05-01T09:00:00',
            },
            'timeZone': 'Asia/Shanghai',
            'rrule': 'FREQ=DAILY;COUNT=3',
          },
          'recurrenceRevision': 1,
          'recurrenceLegacyState': 'knownZoned',
        },
      );
      final read = await _toolData(app, token, 'list_task_occurrences', {
        'task_id': taskId,
        'from': '2035-05-01T00:00:00Z',
        'to': '2035-05-04T00:00:00Z',
      });
      final occurrences = read['occurrences'] as List;
      expect(occurrences, hasLength(3));
      final first = occurrences.first as Map<String, dynamic>;
      final firstId = first['occurrence_id'] as String;
      expect(first['status'], 'pending');
      final completed = await _toolData(app, token, 'complete_task', {
        'task_id': taskId,
        'occurrence_id': firstId,
      });
      expect(completed['occurrence_id'], firstId);
      final completedProjection =
          await _toolData(app, token, 'list_task_occurrences', {
            'task_id': taskId,
            'from': '2035-05-01T00:00:00Z',
            'to': '2035-05-04T00:00:00Z',
          });
      expect(
        (completedProjection['occurrences'] as List).first['actionable'],
        isFalse,
      );
      final reopened = await _toolData(app, token, 'reopen_task', {
        'task_id': taskId,
        'occurrence_id': firstId,
      });
      expect(reopened['occurrence_id'], firstId);
      final skippedId = occurrences[1]['occurrence_id'] as String;
      await _seed(
        app,
        userId,
        taskInstanceStateRecordId(taskId, skippedId),
        type: RecordType.taskInstanceState,
        fields: TaskInstanceStatePayload(
          todoSyncId: taskId,
          occurrenceId: skippedId,
          status: 'skipped',
          completedAt: null,
          updatedAt: DateTime.utc(2035, 5, 1),
        ).toJson(),
      );
      final after = await _toolData(app, token, 'list_task_occurrences', {
        'task_id': taskId,
        'from': '2035-05-01T00:00:00Z',
        'to': '2035-05-04T00:00:00Z',
      });
      expect((after['occurrences'] as List).first['status'], 'pending');
      expect((after['occurrences'] as List).first['actionable'], isTrue);
      expect((after['occurrences'] as List)[1]['actionable'], isFalse);
      await _toolError(app, token, 'complete_task', {
        'task_id': taskId,
        'occurrence_id': 'v2:DATE:2035-05-09',
      });
      final states = await app.db.select(app.db.records).get();
      expect(
        states.where(
          (row) => row.type == RecordType.taskInstanceState.wireName,
        ),
        hasLength(2),
      );
    },
  );

  test(
    'structured recurrence round-trips through the RFC payload and expands',
    () async {
      final start = now().add(const Duration(days: 2));
      // One instant for the whole case: a second call would let the wall clock
      // cross a second boundary between the request and the expectation, and
      // the canonical UNTIL would differ by exactly that second.
      final until = now().add(const Duration(days: 30));
      final created = await _toolData(app, token, 'create_event', {
        'title': 'Weekly review',
        'start': iso(start),
        'end': iso(start.add(const Duration(hours: 1))),
        'recurrence': {'freq': 'WEEKLY', 'interval': 1, 'until': iso(until)},
      });
      final id = (created['event'] as Map)['event_id'] as String;

      final row = await _row(app, userId, id);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      final rruleString = payload['rrule'] as String;
      expect(rruleString, contains('FREQ=WEEKLY'));
      expect(rruleString, contains('INTERVAL=1'));

      final parsed = parseRruleStructured({
        'freq': 'WEEKLY',
        'interval': 1,
        'until': iso(until),
      }, 'recurrence');
      expect(
        parsed,
        rruleString,
        reason: 'structured object must serialize deterministically',
      );

      final events = await _toolData(app, token, 'get_events', {
        'from': iso(now()),
        'to': iso(now().add(const Duration(days: 30))),
        'limit': 200,
      });
      final instances = (events['events'] as List)
          .where((e) => e['event_id'] == id)
          .toList();
      expect(
        instances.length,
        greaterThanOrEqualTo(2),
        reason: 'weekly rule expands inside the window',
      );
      final starts = instances
          .map((e) => DateTime.parse((e as Map)['start'] as String))
          .toList();
      for (var i = 1; i < starts.length; i++) {
        expect(
          starts[i].difference(starts[i - 1]),
          const Duration(days: 7),
          reason: 'WEEKLY interval 1 steps by seven days',
        );
      }
    },
  );

  test(
    'create_event stores timezone and expands wall-clock recurrence in it',
    () async {
      final created = await _toolData(app, token, 'create_event', {
        'title': 'Morning check-in',
        'start': '2026-03-06T14:00:00Z',
        'end': '2026-03-06T14:30:00Z',
        'timezone': 'America/New_York',
        'recurrence': {'freq': 'DAILY', 'count': 4},
      });
      final id = (created['event'] as Map)['event_id'] as String;
      final row = await _row(app, userId, id);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['timezone'], 'America/New_York');

      final events = await _toolData(app, token, 'get_events', {
        'from': '2026-03-05T00:00:00Z',
        'to': '2026-03-12T00:00:00Z',
        'limit': 200,
      });
      final starts = (events['events'] as List)
          .where((e) => (e as Map)['event_id'] == id)
          .map((e) => DateTime.parse((e as Map)['start'] as String).toUtc())
          .toList();
      expect(starts, [
        DateTime.utc(2026, 3, 6, 14),
        DateTime.utc(2026, 3, 7, 14),
        DateTime.utc(2026, 3, 8, 13),
        DateTime.utc(2026, 3, 9, 13),
      ]);
    },
  );

  group('update_event', () {
    test('PATCH only the provided fields', () async {
      await _seed(
        app,
        userId,
        'ev-patch',
        type: RecordType.event,
        fields: {
          'summary': 'Keep me',
          'description': null,
          'location': null,
          'startDt': iso(now().add(const Duration(days: 1))),
          'endDt': iso(now().add(const Duration(days: 1, hours: 1))),
          'isAllDay': false,
          'rrule': null,
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'update_event', {
        'event_id': 'ev-patch',
        'description': 'patched',
      });
      final event = data['event'] as Map<String, dynamic>;
      expect(event['title'], 'Keep me');
      expect(event['description'], 'patched');
      expect(event['start'], matches(RegExp(r'Z$')));

      final row = await _row(app, userId, 'ev-patch');
      expect(row!.rev, 2);
    });

    test('PATCH updates timezone', () async {
      await _seed(
        app,
        userId,
        'ev-timezone',
        type: RecordType.event,
        fields: {
          'summary': 'Zoned',
          'startDt': '2026-03-06T14:00:00Z',
          'endDt': '2026-03-06T14:30:00Z',
          'isAllDay': false,
          'rrule': null,
          'timezone': 'America/New_York',
          'deletedAt': null,
        },
      );
      await _toolData(app, token, 'update_event', {
        'event_id': 'ev-timezone',
        'timezone': 'Asia/Shanghai',
      });
      final row = await _row(app, userId, 'ev-timezone');
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['timezone'], 'Asia/Shanghai');
    });

    test('missing event reports EVENT_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'update_event', {
        'event_id': 'missing-event',
        'title': 'x',
      });
      expect(payload['code'], 'EVENT_NOT_FOUND');
      expect(payload['hint'], contains('get_events'));
    });
  });

  group('trash_event', () {
    test('soft-deletes via payload deletedAt, not a tombstone', () async {
      await _seed(
        app,
        userId,
        'ev-trash-me',
        type: RecordType.event,
        fields: {
          'summary': 'Bye',
          'startDt': iso(now().add(const Duration(days: 4))),
          'endDt': iso(now().add(const Duration(days: 4, hours: 1))),
          'isAllDay': false,
          'rrule': null,
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'trash_event', {
        'event_id': 'ev-trash-me',
      });
      expect((data['event'] as Map)['trashed'], isTrue);
      expect(data['trashed'], true);

      final live = await _liveIds(app.db, userId: userId);
      expect(live, isNot(contains('ev-trash-me')));
      final trashed = await _liveIds(app.db, userId: userId, trashedOnly: true);
      expect(trashed, contains('ev-trash-me'));

      final row = await _row(app, userId, 'ev-trash-me');
      expect(
        row!.deleted,
        isFalse,
        reason: 'trash is soft (deletedAt), not a device tombstone',
      );
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      expect(payload['deletedAt'], matches(RegExp(r'Z$')));
      expect(
        payload['summary'],
        'Bye',
        reason: 'payload body survives for recycle-bin restore',
      );
    });

    test('missing event reports EVENT_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'trash_event', {
        'event_id': 'absent',
      });
      expect(payload['code'], 'EVENT_NOT_FOUND');
      expect(payload['hint'], isNotEmpty);
    });
  });

  group('relations (§23)', () {
    test('tags are entities and keep the reserved Agent lane', () async {
      final created = await _toolData(app, token, 'create_task', {
        'title': 'Tagged task',
        'tags': ['home', 'ai'],
      });
      final id = (created['task'] as Map)['task_id'] as String;
      expect((created['task'] as Map)['tags'], ['home', 'ai', agentTagName]);

      await _toolData(app, token, 'update_task', {
        'task_id': id,
        'tags': ['home'],
      });
      var task = await _toolData(app, token, 'get_task', {'task_id': id});
      expect((task['task'] as Map)['tags'], ['home', agentTagName]);

      await _toolData(app, token, 'update_task', {
        'task_id': id,
        'tags': <String>[],
      });
      task = await _toolData(app, token, 'get_task', {'task_id': id});
      expect((task['task'] as Map)['tags'], [agentTagName]);
    });

    test('spaces scope tasks, expose provenance, and keep shared inbox visible',
        () async {
      Future<void> seedSpace(String slug, String name) => _seed(
            app,
            userId,
            'space-$slug',
            type: RecordType.space,
            fields: {
              'slug': slug,
              'name': name,
              'description': null,
              'kind': 'project',
              'color': '#5F7183',
              'deletedAt': null,
            },
          );
      await seedSpace('dayspark', 'DaySpark');
      await seedSpace('other', 'Other Project');

      final dayspark = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Dayspark task', 'tags': ['work']},
      );
      final daysparkTask = dayspark['task'] as Map;
      final daysparkId = daysparkTask['task_id'] as String;
      expect(daysparkTask['space'], 'dayspark');
      expect(daysparkTask['created_by'], 'agent');
      expect(daysparkTask['last_modified_by'], 'agent');
      expect(daysparkTask['tags'], ['work', agentTagName]);

      final other = await _toolDataInSpace(
        app,
        token,
        'other',
        'create_task',
        {'title': 'Other task'},
      );
      final otherTask = other['task'] as Map;
      final otherId = otherTask['task_id'] as String;
      expect(otherTask['space'], 'other');
      expect(otherTask['tags'], [agentTagName]);

      final shared = await _toolDataInSpace(
        app,
        token,
        'shared',
        'create_task',
        {'title': 'Shared task'},
      );
      expect((shared['task'] as Map)['space'], 'shared');

      // No header means the personal space.
      final personal = await _toolData(app, token, 'create_task', {
        'title': 'Personal task',
      });
      expect((personal['task'] as Map)['space'], 'personal');

      final daysparkList = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'list_tasks',
        {'status': 'any'},
      );
      expect(daysparkList['session_space'], 'dayspark');
      final daysparkTitles = (daysparkList['tasks'] as List)
          .map((task) => (task as Map)['title'])
          .toSet();
      expect(daysparkTitles, containsAll(['Dayspark task', 'Shared task']));
      expect(
        daysparkTitles,
        isNot(contains(anyOf('Other task', 'Personal task'))),
      );

      final explicit = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'list_tasks',
        {'status': 'any', 'space': 'other'},
      );
      expect(
        (explicit['tasks'] as List)
            .map((task) => (task as Map)['title'])
            .toSet(),
        {'Other task'},
      );

      final all = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'list_tasks',
        {'status': 'any', 'space': 'all'},
      );
      expect(
        (all['tasks'] as List).map((task) => (task as Map)['title']).toSet(),
        containsAll([
          'Dayspark task',
          'Other task',
          'Shared task',
          'Personal task',
        ]),
      );

      final personalList = await _toolData(app, token, 'list_tasks', {
        'status': 'any',
      });
      final personalTitles = (personalList['tasks'] as List)
          .map((task) => (task as Map)['title'])
          .toSet();
      expect(personalTitles, containsAll(['Personal task', 'Shared task']));
      expect(
        personalTitles,
        isNot(contains(anyOf('Dayspark task', 'Other task'))),
      );

      final search = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'search',
        {'query': 'task', 'kind': 'task'},
      );
      final searchTitles = (search['results'] as List)
          .map((task) => (task as Map)['title'])
          .toSet();
      expect(
        searchTitles,
        isNot(contains(anyOf('Other task', 'Personal task'))),
      );

      final getError = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'get_task',
        {'task_id': otherId},
      );
      expect(getError['code'], 'SPACE_SCOPE');
      final getOther = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'get_task',
        {'task_id': otherId, 'space': 'other'},
      );
      expect((getOther['task'] as Map)['space'], 'other');

      final updateError = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'update_task',
        {'task_id': otherId, 'title': 'Hijacked'},
      );
      expect(updateError['code'], 'SPACE_SCOPE');
      final updatedOther = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'update_task',
        {'task_id': otherId, 'space': 'other', 'title': 'Updated other'},
      );
      expect((updatedOther['task'] as Map)['last_modified_by'], 'agent');

      final completeError = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'complete_task',
        {'task_id': otherId},
      );
      expect(completeError['code'], 'SPACE_SCOPE');
      final completedOther = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'complete_task',
        {'task_id': otherId, 'space': 'other'},
      );
      expect((completedOther['task'] as Map)['space'], 'other');
      expect((completedOther['task'] as Map)['last_modified_by'], 'agent');

      final parentError = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Child', 'parent_id': otherId},
      );
      expect(parentError['code'], 'SPACE_SCOPE');

      final child = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Subtask', 'parent_id': daysparkId},
      );
      expect((child['task'] as Map)['space'], 'dayspark');
      expect((child['task'] as Map)['tags'], [agentTagName]);

      final explicitCreate = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Filed directly', 'space': 'other'},
      );
      expect((explicitCreate['task'] as Map)['space'], 'other');

      final allWrite = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Nope', 'space': 'all'},
      );
      expect(allWrite['code'], 'VALIDATION');

      final unknownSpace = await _toolErrorInSpace(
        app,
        token,
        'dayspark',
        'list_tasks',
        {'status': 'any', 'space': 'ghost'},
      );
      expect(unknownSpace['code'], 'SPACE_NOT_FOUND');

      final spaces = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'list_spaces',
        {},
      );
      expect(spaces['session_space'], 'dayspark');
      expect(spaces['session_space_known'], true);
      expect(spaces['shared_space'], 'shared');
      final listed = (spaces['spaces'] as List).cast<Map>();
      expect(
        listed.map((space) => space['slug']),
        containsAll(['personal', 'shared', 'dayspark', 'other']),
      );
      final daysparkEntry =
          listed.firstWhere((space) => space['slug'] == 'dayspark');
      expect(daysparkEntry['is_session_default'], true);
      expect(daysparkEntry['visible_by_default'], true);
      expect(daysparkEntry['open_task_count'], greaterThanOrEqualTo(1));

      // An unknown session space is rejected by tools but list_spaces still
      // explains the known spaces so the caller can recover.
      final unknownSessionError = await _toolErrorInSpace(
        app,
        token,
        'ghost-session',
        'list_tasks',
        {'status': 'any'},
      );
      expect(unknownSessionError['code'], 'SPACE_NOT_FOUND');
      final recovery = await _toolDataInSpace(
        app,
        token,
        'ghost-session',
        'list_spaces',
        {},
      );
      expect(recovery['session_space_known'], false);
    });

    test('human edits and destructive writes require confirm or expected_rev',
        () async {
      await _seed(
        app,
        userId,
        'human-task',
        type: RecordType.todo,
        fields: {
          'summary': 'Human task',
          'description': null,
          'status': 'NEEDS-ACTION',
          'deletedAt': null,
          'spaceId': 'personal',
          'createdBy': 'human',
          'lastModifiedBy': 'human',
        },
      );
      final before = await _toolData(app, token, 'get_task', {
        'task_id': 'human-task',
      });
      final rev = ((before['task'] as Map)['rev'] as int);
      expect((before['task'] as Map)['created_by'], 'human');
      expect((before['task'] as Map)['last_modified_by'], 'human');

      final needsConfirm = await _toolError(app, token, 'update_task', {
        'task_id': 'human-task',
        'title': 'Agent overwrite',
      });
      expect(needsConfirm['code'], 'CONFIRMATION_REQUIRED');

      final stale = await _toolError(app, token, 'update_task', {
        'task_id': 'human-task',
        'title': 'Stale overwrite',
        'expected_rev': rev + 5,
      });
      expect(stale['code'], 'WRITE_CONFLICT');
      expect(stale['current_rev'], rev);

      final confirmed = await _toolData(app, token, 'update_task', {
        'task_id': 'human-task',
        'title': 'Agent edit with expected rev',
        'expected_rev': rev,
      });
      var task = confirmed['task'] as Map;
      expect(task['title'], 'Agent edit with expected rev');
      expect(task['last_modified_by'], 'agent');
      expect(task['created_by'], 'human');

      // The agent's own last edit no longer needs confirmation.
      final followUp = await _toolData(app, token, 'update_task', {
        'task_id': 'human-task',
        'title': 'Agent follow-up',
      });
      expect((followUp['task'] as Map)['title'], 'Agent follow-up');

      final completeStale = await _toolError(app, token, 'complete_task', {
        'task_id': 'human-task',
        'expected_rev': 1,
      });
      expect(completeStale['code'], 'WRITE_CONFLICT');
      final currentRev =
          ((followUp['task'] as Map)['rev'] as int);
      final completed = await _toolData(app, token, 'complete_task', {
        'task_id': 'human-task',
        'expected_rev': currentRev,
      });
      expect((completed['task'] as Map)['last_modified_by'], 'agent');

      final trashHuman = await _toolError(app, token, 'trash_task', {
        'task_id': 'human-task',
      });
      expect(trashHuman['code'], 'CONFIRMATION_REQUIRED');
      final trashedHuman = await _toolData(app, token, 'trash_task', {
        'task_id': 'human-task',
        'confirm': true,
      });
      expect(trashedHuman['trashed'], true);

      // Cross-space trash from another session space needs confirmation.
      await _seed(
        app,
        userId,
        'space-dayspark',
        type: RecordType.space,
        fields: {
          'slug': 'dayspark',
          'name': 'DaySpark',
          'description': null,
          'kind': 'project',
          'color': '#5F7183',
          'deletedAt': null,
        },
      );
      final projectTask = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Project task'},
      );
      final projectId = (projectTask['task'] as Map)['task_id'] as String;
      final crossTrash = await _toolErrorInSpace(
        app,
        token,
        'personal',
        'trash_task',
        {'task_id': projectId, 'space': 'dayspark'},
      );
      expect(crossTrash['code'], 'CONFIRMATION_REQUIRED');
      final crossTrashOk = await _toolDataInSpace(
        app,
        token,
        'personal',
        'trash_task',
        {'task_id': projectId, 'space': 'dayspark', 'confirm': true},
      );
      expect(crossTrashOk['trashed'], true);

      // Agent-created task in the session space can be trashed without confirm.
      final ownTask = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'create_task',
        {'title': 'Scratch task'},
      );
      final ownId = (ownTask['task'] as Map)['task_id'] as String;
      final ownTrash = await _toolDataInSpace(
        app,
        token,
        'dayspark',
        'trash_task',
        {'task_id': ownId},
      );
      expect(ownTrash['trashed'], true);
    });

    test('a reminder is a record, not a payload scalar', () async {
      final trigger = now().add(const Duration(hours: 2));
      final created = await _toolData(app, token, 'create_task', {
        'title': 'Ring me',
        'reminder': iso(trigger),
      });
      final task = created['task'] as Map;
      final id = task['task_id'] as String;
      expect(task['reminder'], matches(RegExp(r'\.\d{6}Z$')));
      expect(
        await _liveIds(app.db, userId: userId, type: RecordType.reminder),
        hasLength(1),
        reason: 'the alarm exists only if a reminder record exists',
      );

      await _toolData(app, token, 'update_task', {
        'task_id': id,
        'reminder': null,
      });
      final after = await _toolData(app, token, 'get_task', {'task_id': id});
      expect((after['task'] as Map)['reminders'], isEmpty);
      expect(
        await _liveIds(app.db, userId: userId, type: RecordType.reminder),
        isEmpty,
        reason: 'clearing the reminder must disarm the old one',
      );
    });

    test('a calendar name resolves to the synced calendar identity', () async {
      await _seed(
        app,
        userId,
        'cal-work',
        type: RecordType.calendar,
        fields: const {'name': 'Work', 'color': '#16A34A', 'isDefault': false},
      );

      final calendars = await _toolData(app, token, 'list_calendars', {});
      expect(
        [
          for (final calendar in calendars['calendars'] as List)
            calendar['name'],
        ],
        ['Work'],
      );

      final created = await _toolData(app, token, 'create_task', {
        'title': 'In the office',
        'calendar': 'work',
      });
      final task = created['task'] as Map;
      expect(task['calendar_sync_id'], 'cal-work');
    });

    test(
      'a calendar name on an account with no calendars is rejected',
      () async {
        final error = await _toolError(app, token, 'create_task', {
          'title': 'Nowhere',
          'calendar': 'Work',
        });
        expect(error['code'], 'VALIDATION');
        expect(error['message'], contains('Work'));
      },
    );

    test(
      'an unknown calendar is a validation error naming the source',
      () async {
        await _seed(
          app,
          userId,
          'cal-work',
          type: RecordType.calendar,
          fields: const {'name': 'Work', 'isDefault': false},
        );
        final error = await _toolError(app, token, 'create_task', {
          'title': 'Nowhere',
          'calendar': 'Office',
        });
        expect(error['code'], 'VALIDATION');
        expect(error['message'], contains('Office'));
        expect(error['hint'], contains('list_calendars'));
      },
    );
  });

  group('create_task', () {
    test('creates a task with due, priority and tags', () async {
      final due = now().add(const Duration(hours: 4));
      final data = await _toolData(app, token, 'create_task', {
        'title': 'AI task',
        'due': iso(due),
        'priority': 3,
        'description': 'from MCP',
        'tags': ['home', 'ai'],
      });
      final task = data['task'] as Map<String, dynamic>;
      final id = task['task_id'] as String;
      expect(task['title'], 'AI task');
      expect(task['priority'], 3);
      expect(task['tags'], ['home', 'ai', agentTagName]);

      final row = await _row(app, userId, id);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['status'], 'NEEDS-ACTION');
      expect(payload['percentComplete'], 0);
      expect(payload['dueDate'], matches(RegExp(r'\.\d{6}Z$')));
      // §23: tags are entities, not strings on the todo payload — the exact
      // thing the product reads when it draws the tag chips.
      expect(
        payload.containsKey('tags'),
        isFalse,
        reason: 'a bare string list here would never reach the tag UI',
      );
      final tagNames = await _toolData(app, token, 'list_tags', {});
      expect([
        for (final tag in tagNames['tags'] as List) tag['name'],
      ], containsAll(['home', 'ai', agentTagName]));
      expect(payload['completedAt'], isNull);
    });

    test('accepts an effort estimate and treats zero as not estimated', () async {
      final timed = await _toolData(app, token, 'create_task', {
        'title': 'Estimated task',
        'effort_minutes': 45,
      });
      final timedTask = timed['task'] as Map<String, dynamic>;
      expect(timedTask['effort_minutes'], 45);
      final row = await _row(app, userId, timedTask['task_id'] as String);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['effortMinutes'], 45);

      final unestimated = await _toolData(app, token, 'create_task', {
        'title': 'Zero effort task',
        'effort_minutes': 0,
      });
      final zeroTask = unestimated['task'] as Map<String, dynamic>;
      expect(zeroTask['effort_minutes'], isNull);
      final zeroRow = await _row(app, userId, zeroTask['task_id'] as String);
      final zeroPayload = jsonDecode(zeroRow!.payloadJson) as Map<String, dynamic>;
      expect(zeroPayload['effortMinutes'], isNull);

      final negative = await _toolError(app, token, 'create_task', {
        'title': 'Negative effort',
        'effort_minutes': -1,
      });
      expect(negative['code'], 'VALIDATION');
    });

    test('batch_create_tasks carries effort_minutes per item', () async {
      final data = await _toolData(app, token, 'batch_create_tasks', {
        'tasks': [
          {'title': 'Batched estimated', 'effort_minutes': 25},
          {'title': 'Batched unestimated'},
        ],
      });
      final results = data['results'] as List;
      expect(results, hasLength(2));
      final first = results[0] as Map<String, dynamic>;
      final firstTask = first['task'] as Map<String, dynamic>;
      expect(firstTask['effort_minutes'], 25);
      final second = results[1] as Map<String, dynamic>;
      expect((second['task'] as Map<String, dynamic>)['effort_minutes'], isNull);
    });

    test('writes ai_autonomy and ai_autonomy_reason to taskJson and payload', () async {
      final data = await _toolData(app, token, 'create_task', {
        'title': 'Fix overflow',
        'ai_autonomy': 'autonomous',
        'ai_autonomy_reason': '  Code fix and local tests  ',
      });
      final task = data['task'] as Map<String, dynamic>;
      expect(task['ai_autonomy'], 'autonomous');
      expect(task['ai_autonomy_reason'], 'Code fix and local tests');
      final row = await _row(app, userId, task['task_id'] as String);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['aiAutonomy'], 'autonomous');
      expect(payload['aiAutonomyReason'], 'Code fix and local tests');

      // No judgement means no reason, even if a reason is passed.
      final unjudged = await _toolData(app, token, 'create_task', {
        'title': 'Unjudged task',
        'ai_autonomy_reason': 'Orphan reason',
      });
      final unjudgedTask = unjudged['task'] as Map<String, dynamic>;
      expect(unjudgedTask['ai_autonomy'], isNull);
      expect(unjudgedTask['ai_autonomy_reason'], isNull);
      final unjudgedRow = await _row(
        app,
        userId,
        unjudgedTask['task_id'] as String,
      );
      final unjudgedPayload =
          jsonDecode(unjudgedRow!.payloadJson) as Map<String, dynamic>;
      expect(unjudgedPayload['aiAutonomy'], isNull);
      expect(unjudgedPayload['aiAutonomyReason'], isNull);
    });

    test('rejects invalid ai_autonomy and ai_autonomy_reason as VALIDATION', () async {
      final unknown = await _toolError(app, token, 'create_task', {
        'title': 'Unknown token',
        'ai_autonomy': 'autonomos',
      });
      expect(unknown['code'], 'VALIDATION');
      expect(unknown['hint'], contains('autonomous'));

      final overlong = await _toolError(app, token, 'create_task', {
        'title': 'Long reason',
        'ai_autonomy': 'autonomous',
        'ai_autonomy_reason': 'x' * 501,
      });
      expect(overlong['code'], 'VALIDATION');

      final nonStringReason = await _toolError(app, token, 'create_task', {
        'title': 'Bad reason type',
        'ai_autonomy': 'autonomous',
        'ai_autonomy_reason': 42,
      });
      expect(nonStringReason['code'], 'VALIDATION');

      final nonStringAutonomy = await _toolError(app, token, 'create_task', {
        'title': 'Bad autonomy type',
        'ai_autonomy': 7,
      });
      expect(nonStringAutonomy['code'], 'VALIDATION');

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(page.records, isEmpty, reason: 'rejected calls must not write');
    });

    test(
      'batch_create_tasks carries autonomy per item and isolates failures',
      () async {
        // A batch with a failed item reports isError: true, so call the tool
        // directly instead of _toolData.
        final result = await _callTool(app, token, 'batch_create_tasks', {
          'tasks': [
            {
              'title': 'Batch autonomous',
              'ai_autonomy': 'autonomous',
              'ai_autonomy_reason': 'Runs locally',
            },
            {
              'title': 'Batch human',
              'ai_autonomy': 'human_required',
              'ai_autonomy_reason': 'Needs a real device',
            },
            {'title': 'Batch invalid', 'ai_autonomy': 'sometimes'},
            {'title': 'Batch unjudged'},
          ],
        });
        expect(result['isError'], isTrue);
        final data = jsonDecode(
          (result['content'] as List).first['text'] as String,
        ) as Map<String, dynamic>;
        expect(data['created'], 3);
      expect(data['failed'], 1);
      final results = data['results'] as List;
      expect(results, hasLength(4));
      final first = results[0] as Map<String, dynamic>;
      expect(first['status'], 'applied');
      expect((first['task'] as Map)['ai_autonomy'], 'autonomous');
      expect((first['task'] as Map)['ai_autonomy_reason'], 'Runs locally');
      final second = results[1] as Map<String, dynamic>;
      expect(second['status'], 'applied');
      expect((second['task'] as Map)['ai_autonomy'], 'human_required');
      expect((second['task'] as Map)['ai_autonomy_reason'], 'Needs a real device');
      final third = results[2] as Map<String, dynamic>;
      expect(third['status'], 'rejected');
      expect(third['code'], 'VALIDATION');
      final fourth = results[3] as Map<String, dynamic>;
      expect(fourth['status'], 'applied');
      expect((fourth['task'] as Map)['ai_autonomy'], isNull);
      expect((fourth['task'] as Map)['ai_autonomy_reason'], isNull);

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(page.records, hasLength(3));
    });

    test('rejects a naive due datetime', () async {
      final payload = await _toolError(app, token, 'create_task', {
        'title': 'Naive due',
        'due': '2026-09-23 10:00:00',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('timezone offset or Z'));
    });

    test('rejects an empty title', () async {
      final payload = await _toolError(app, token, 'create_task', {
        'title': '   ',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('title'));
    });
  });

  group('idempotency_key', () {
    test('same key with the same body replays the original result', () async {
      final args = <String, Object?>{
        'title': 'Idempotent',
        'due': iso(now().add(const Duration(days: 1))),
        'idempotency_key': 'ai-key-1',
      };
      final first = await _toolData(app, token, 'create_task', args);
      final second = await _toolData(app, token, 'create_task', args);

      final firstTask = first['task'] as Map<String, dynamic>;
      final secondTask = second['task'] as Map<String, dynamic>;
      expect(secondTask['task_id'], firstTask['task_id']);
      expect(secondTask, firstTask);
      expect((second['op'] as Map)['rev'], (first['op'] as Map)['rev']);

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(
        page.records,
        hasLength(1),
        reason: 'replay must not create a second record',
      );
    });

    test('same key with a different body is rejected as VALIDATION', () async {
      final first = await _toolData(app, token, 'create_task', {
        'title': 'Original',
        'idempotency_key': 'ai-key-2',
      });
      final payload = await _toolError(app, token, 'create_task', {
        'title': 'Different',
        'idempotency_key': 'ai-key-2',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('idempotency_key'));
      expect(payload['hint'], contains('idempotency_key'));

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(
        page.records,
        hasLength(1),
        reason: 'the conflicting call must not write',
      );
      expect((first['task'] as Map)['title'], 'Original');
    });
  });

  group('update_task', () {
    test('PATCH only the provided fields', () async {
      await _seed(
        app,
        userId,
        'td-patch',
        type: RecordType.todo,
        fields: {
          'summary': 'Original title',
          'dueDate': null,
          'priority': 1,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'update_task', {
        'task_id': 'td-patch',
        'priority': 5,
      });
      final task = data['task'] as Map<String, dynamic>;
      expect(task['title'], 'Original title');
      expect(task['priority'], 5);
      expect(task['status'], 'NEEDS-ACTION');
    });

    test('sets, clears and zero-normalises effort_minutes', () async {
      await _seed(
        app,
        userId,
        'td-effort',
        type: RecordType.todo,
        fields: {
          'summary': 'Effort task',
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
        },
      );
      final set = await _toolData(app, token, 'update_task', {
        'task_id': 'td-effort',
        'effort_minutes': 30,
      });
      expect((set['task'] as Map<String, dynamic>)['effort_minutes'], 30);

      final cleared = await _toolData(app, token, 'update_task', {
        'task_id': 'td-effort',
        'effort_minutes': null,
      });
      expect((cleared['task'] as Map<String, dynamic>)['effort_minutes'], isNull);

      final zeroed = await _toolData(app, token, 'update_task', {
        'task_id': 'td-effort',
        'effort_minutes': 0,
      });
      expect((zeroed['task'] as Map<String, dynamic>)['effort_minutes'], isNull);
    });

    test('missing task reports TASK_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'update_task', {
        'task_id': 'absent-task',
        'title': 'x',
      });
      expect(payload['code'], 'TASK_NOT_FOUND');
      expect(payload['hint'], contains('list_tasks'));
    });

    test('rejects cyclic parent_id on create and update', () async {
      final root = await _toolData(app, token, 'create_task', {
        'title': 'Root',
      });
      final rootId = (root['task'] as Map)['task_id'] as String;
      final child = await _toolData(app, token, 'create_task', {
        'title': 'Child',
        'parent_id': rootId,
      });
      final childId = (child['task'] as Map)['task_id'] as String;
      final grandchild = await _toolData(app, token, 'create_task', {
        'title': 'Grandchild',
        'parent_id': childId,
      });
      final grandchildId = (grandchild['task'] as Map)['task_id'] as String;
      expect((grandchild['task'] as Map)['parent_id'], childId);

      final selfError = await _toolError(app, token, 'update_task', {
        'task_id': rootId,
        'parent_id': rootId,
      });
      expect(selfError['code'], 'TASK_CYCLE');
      expect(selfError['hint'], contains('acyclic'));
      expect(selfError['task_id'], rootId);
      expect(selfError['parent_id'], rootId);

      final descendantError = await _toolError(app, token, 'update_task', {
        'task_id': rootId,
        'parent_id': grandchildId,
      });
      expect(descendantError['code'], 'TASK_CYCLE');
      expect(descendantError['hint'], contains('descendants'));

      final unchanged = await _toolData(app, token, 'get_task', {
        'task_id': rootId,
      });
      expect((unchanged['task'] as Map)['parent_id'], isNull);
    });

    test('allows moving a task to a non-descendant parent', () async {
      final first = await _toolData(app, token, 'create_task', {
        'title': 'First',
      });
      final firstId = (first['task'] as Map)['task_id'] as String;
      final child = await _toolData(app, token, 'create_task', {
        'title': 'Child',
        'parent_id': firstId,
      });
      final childId = (child['task'] as Map)['task_id'] as String;
      final other = await _toolData(app, token, 'create_task', {
        'title': 'Other',
      });
      final otherId = (other['task'] as Map)['task_id'] as String;

      final moved = await _toolData(app, token, 'update_task', {
        'task_id': childId,
        'parent_id': otherId,
      });
      expect((moved['task'] as Map)['parent_id'], otherId);
    });

    test('sets, edits and clears ai_autonomy and ai_autonomy_reason', () async {
      await _seed(
        app,
        userId,
        'td-autonomy',
        type: RecordType.todo,
        fields: {
          'summary': 'Autonomy task',
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'deletedAt': null,
        },
      );
      final set = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': 'autonomous',
        'ai_autonomy_reason': 'Local fix',
      });
      final setTask = set['task'] as Map<String, dynamic>;
      expect(setTask['ai_autonomy'], 'autonomous');
      expect(setTask['ai_autonomy_reason'], 'Local fix');

      // Reason-only update keeps the current judgement.
      final reasonOnly = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy_reason': 'Needs a phone check',
      });
      expect((reasonOnly['task'] as Map)['ai_autonomy'], 'autonomous');
      expect(
        (reasonOnly['task'] as Map)['ai_autonomy_reason'],
        'Needs a phone check',
      );

      // Changing only the judgement keeps the reason.
      final judgementOnly = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': 'human_required',
      });
      expect((judgementOnly['task'] as Map)['ai_autonomy'], 'human_required');
      expect(
        (judgementOnly['task'] as Map)['ai_autonomy_reason'],
        'Needs a phone check',
      );

      // ai_autonomy: null clears both judgement and reason.
      final cleared = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': null,
      });
      expect((cleared['task'] as Map)['ai_autonomy'], isNull);
      expect((cleared['task'] as Map)['ai_autonomy_reason'], isNull);
      final row = await _row(app, userId, 'td-autonomy');
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['aiAutonomy'], isNull);
      expect(payload['aiAutonomyReason'], isNull);

      // Explicit null autonomy with a reason in the same call stays null.
      final nullWithReason = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': null,
        'ai_autonomy_reason': 'Should be ignored',
      });
      expect((nullWithReason['task'] as Map)['ai_autonomy'], isNull);
      expect((nullWithReason['task'] as Map)['ai_autonomy_reason'], isNull);

      // Reason-only update while the judgement is null keeps the reason null.
      final reasonWhileNull = await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy_reason': 'Orphan reason',
      });
      expect((reasonWhileNull['task'] as Map)['ai_autonomy'], isNull);
      expect((reasonWhileNull['task'] as Map)['ai_autonomy_reason'], isNull);

      // Invalid values are VALIDATION errors and do not touch the row.
      await _toolData(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': 'autonomous',
        'ai_autonomy_reason': 'Still local',
      });
      final badToken = await _toolError(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': 'maybe',
      });
      expect(badToken['code'], 'VALIDATION');
      final tooLong = await _toolError(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy_reason': 'y' * 501,
      });
      expect(tooLong['code'], 'VALIDATION');
      final badType = await _toolError(app, token, 'update_task', {
        'task_id': 'td-autonomy',
        'ai_autonomy': ['autonomous'],
      });
      expect(badType['code'], 'VALIDATION');
      final after = await _toolData(app, token, 'get_task', {
        'task_id': 'td-autonomy',
      });
      expect((after['task'] as Map)['ai_autonomy'], 'autonomous');
      expect((after['task'] as Map)['ai_autonomy_reason'], 'Still local');
    });
  });

  group('complete_task', () {
    test(
      'marks the task completed with completedAt and percentComplete',
      () async {
        await _seed(
          app,
          userId,
          'td-finish',
          type: RecordType.todo,
          fields: {
            'summary': 'Finish it',
            'dueDate': null,
            'priority': 0,
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'completedAt': null,
            'deletedAt': null,
          },
        );
        final data = await _toolData(app, token, 'complete_task', {
          'task_id': 'td-finish',
        });
        final task = data['task'] as Map<String, dynamic>;
        expect(task['status'], 'COMPLETED');
        expect(task['completed_at'], matches(RegExp(r'Z$')));
        expect(task['percent'], 100);

        final row = await _row(app, userId, 'td-finish');
        final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
        expect(payload['status'], 'COMPLETED');
        expect(payload['percentComplete'], 100);
        expect(payload['completedAt'], isNotNull);
      },
    );

    test(
      'requires an occurrence identity for recurring task completion',
      () async {
        const occurrenceId = 'v1:DT:2030-01-07T10:00:00@UTC';
        await _seed(
          app,
          userId,
          'td-recurring-finish',
          type: RecordType.todo,
          fields: {
            'summary': 'Recurring',
            'status': 'NEEDS-ACTION',
            'rrule': 'FREQ=DAILY;COUNT=2',
            'recurrenceSpec': {
              'anchor': {
                'source': 'start',
                'valueType': 'dateTime',
                'value': '2030-01-07T10:00:00',
              },
              'timeZone': 'UTC',
              'rrule': 'FREQ=DAILY;COUNT=2',
            },
            'recurrenceRevision': 1,
            'recurrenceLegacyState': 'knownZoned',
            'deletedAt': null,
          },
        );
        final missingIdentity = await _toolError(app, token, 'complete_task', {
          'task_id': 'td-recurring-finish',
        });
        expect(missingIdentity['code'], 'invalid_params');
        final result = await _toolData(app, token, 'complete_task', {
          'task_id': 'td-recurring-finish',
          'occurrence_id': occurrenceId,
        });
        expect(result['occurrence_id'], occurrenceId);
        final todo = await _row(app, userId, 'td-recurring-finish');
        expect(
          (jsonDecode(todo!.payloadJson) as Map<String, dynamic>)['status'],
          'NEEDS-ACTION',
        );
        final state = await _row(
          app,
          userId,
          taskInstanceStateRecordId('td-recurring-finish', occurrenceId),
        );
        expect(state?.type, RecordType.taskInstanceState.wireName);
      },
    );

    test('missing task reports TASK_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'complete_task', {
        'task_id': 'nope',
      });
      expect(payload['code'], 'TASK_NOT_FOUND');
      expect(payload['hint'], contains('list_tasks'));
    });
  });

  group('reopen_task', () {
    test('reopens a completed task', () async {
      await _seed(
        app,
        userId,
        'td-reopen',
        type: RecordType.todo,
        fields: {
          'summary': 'Done before',
          'dueDate': null,
          'priority': 0,
          'status': 'COMPLETED',
          'percentComplete': 100,
          'completedAt': iso(now().subtract(const Duration(hours: 1))),
          'deletedAt': null,
        },
      );
      final data = await _toolData(app, token, 'reopen_task', {
        'task_id': 'td-reopen',
      });
      final task = data['task'] as Map<String, dynamic>;
      expect(task['status'], 'NEEDS-ACTION');
      expect(task['completed_at'], isNull);
      expect(task['percent'], 0);
    });

    test('missing task reports TASK_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'reopen_task', {
        'task_id': 'nope',
      });
      expect(payload['code'], 'TASK_NOT_FOUND');
      expect(payload['hint'], isNotEmpty);
    });
  });

  group('snooze_task', () {
    test('defers the task due date to the snooze instant', () async {
      await _seed(
        app,
        userId,
        'td-snooze',
        type: RecordType.todo,
        fields: {
          'summary': 'Later please',
          'dueDate': iso(now().add(const Duration(hours: 1))),
          'priority': 0,
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'completedAt': null,
          'deletedAt': null,
        },
      );
      final until = now().add(const Duration(hours: 6));
      final data = await _toolData(app, token, 'snooze_task', {
        'task_id': 'td-snooze',
        'until': iso(until),
      });
      final task = data['task'] as Map<String, dynamic>;
      expect(
        DateTime.parse(task['due'] as String),
        until,
        reason: 'snooze moves the synced due instant',
      );

      final row = await _row(app, userId, 'td-snooze');
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['dueDate'], iso(until));
      expect(
        payload['status'],
        'NEEDS-ACTION',
        reason: 'snooze never touches completion state',
      );
      expect(payload['completedAt'], isNull);
    });

    test('rejects a naive until datetime', () async {
      await _seed(
        app,
        userId,
        'td-snooze-naive',
        type: RecordType.todo,
        fields: {
          'summary': 'x',
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
        },
      );
      final payload = await _toolError(app, token, 'snooze_task', {
        'task_id': 'td-snooze-naive',
        'until': '2026-09-24T09:00:00',
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['hint'], contains('timezone offset or Z'));
    });

    test('missing task reports TASK_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'snooze_task', {
        'task_id': 'ghost',
        'until': iso(now().add(const Duration(days: 1))),
      });
      expect(payload['code'], 'TASK_NOT_FOUND');
      expect(payload['hint'], contains('list_tasks'));
    });
  });

  group('trash_task', () {
    test('soft-deletes the task into the trash view', () async {
      await _seed(
        app,
        userId,
        'td-trash-me',
        type: RecordType.todo,
        fields: {
          'summary': 'Trash me',
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'deletedAt': null,
          'createdBy': 'agent',
          'lastModifiedBy': 'agent',
        },
      );
      final data = await _toolData(app, token, 'trash_task', {
        'task_id': 'td-trash-me',
      });
      expect((data['task'] as Map)['trashed'], isTrue);

      final live = await _liveIds(app.db, userId: userId);
      expect(live, isNot(contains('td-trash-me')));
      final trash = await _liveIds(app.db, userId: userId, trashedOnly: true);
      expect(trash, contains('td-trash-me'));

      final row = await _row(app, userId, 'td-trash-me');
      expect(row!.deleted, isFalse);
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      expect(payload['deletedAt'], matches(RegExp(r'Z$')));
      expect(payload['summary'], 'Trash me');
    });

    test('missing task reports TASK_NOT_FOUND', () async {
      final payload = await _toolError(app, token, 'trash_task', {
        'task_id': 'absent',
      });
      expect(payload['code'], 'TASK_NOT_FOUND');
      expect(payload['hint'], contains('list_tasks'));
    });
  });

  group('batch_create_tasks', () {
    test('creates every task in one call', () async {
      final data = await _toolData(app, token, 'batch_create_tasks', {
        'tasks': [
          {'title': 'Batch one'},
          {
            'title': 'Batch two',
            'due': iso(now().add(const Duration(days: 2))),
            'priority': 2,
          },
        ],
      });
      expect(data['created'], 2);
      expect(data['failed'], 0);
      final results = data['results'] as List;
      expect(results, hasLength(2));
      expect(results.map((r) => (r as Map)['status']), ['applied', 'applied']);

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(page.records, hasLength(2));
    });

    test('an invalid item fails the batch with a validation error', () async {
      final payload = await _toolError(app, token, 'batch_create_tasks', {
        'tasks': [
          {'title': 'ok'},
          {'priority': 1},
        ],
      });
      expect(payload['code'], 'VALIDATION');
      expect(payload['message'], contains('tasks'));
      expect(payload['hint'], isNotEmpty);

      final page = await queryRecords(
        app.db,
        userId: userId,
        type: RecordType.todo,
      );
      expect(
        page.records,
        isEmpty,
        reason: 'schema validation runs before any write',
      );
    });
  });

  group('claim_next_task', () {
    Map<String, Object?> autonomousTask(
      String title, {
      int? priority,
      String? due,
      String? createdAt,
      String? status,
    }) => {
      'summary': title,
      'status': status ?? 'NEEDS-ACTION',
      'percentComplete': 0,
      'deletedAt': null,
      'priority': priority ?? 0,
      'dueDate': due,
      'createdAt': createdAt,
      'aiAutonomy': 'autonomous',
      'createdBy': 'agent',
      'lastModifiedBy': 'agent',
    };

    test(
      'orders autonomous tasks by priority, due, created and id',
      () async {
        const base = '2026-12-01T00:00:00.000000Z';
        await _seed(
          app,
          userId,
          'td-claim-low',
          type: RecordType.todo,
          fields: autonomousTask(
            'Low priority',
            priority: 1,
            due: '2026-12-10T00:00:00.000000Z',
            createdAt: base,
          ),
        );
        await _seed(
          app,
          userId,
          'td-claim-high-late',
          type: RecordType.todo,
          fields: autonomousTask(
            'High, due later',
            priority: 4,
            due: '2026-12-20T00:00:00.000000Z',
            createdAt: base,
          ),
        );
        await _seed(
          app,
          userId,
          'td-claim-high-nodue',
          type: RecordType.todo,
          fields: autonomousTask('High, no due', priority: 4, createdAt: base),
        );
        await _seed(
          app,
          userId,
          'td-claim-high-soon',
          type: RecordType.todo,
          fields: autonomousTask(
            'High, due soon',
            priority: 4,
            due: '2026-12-05T00:00:00.000000Z',
            createdAt: base,
          ),
        );
        await _seed(
          app,
          userId,
          'td-claim-high-tie-created',
          type: RecordType.todo,
          fields: autonomousTask(
            'High, due soon, earlier',
            priority: 4,
            due: '2026-12-05T00:00:00.000000Z',
            createdAt: '2026-11-01T00:00:00.000000Z',
          ),
        );

        // The claim itself is read-only: records, ops and seq stay identical
        // and the same task is returned again until it is completed.
        final recordsBefore = (await app.db.select(app.db.records).get())
            .map((r) => '${r.id}:${r.rev}:${r.payloadJson}')
            .toList();
        final opsBefore = await app.db.select(app.db.syncOps).get();
        final seqBefore = (await app.db.select(app.db.revisions).get())
            .map((r) => r.seq)
            .toList();

        final firstClaim = await _toolData(app, token, 'claim_next_task', {});
        expect(firstClaim['session_space'], 'personal');
        expect(firstClaim['skipped'], isEmpty);
        expect(
          (firstClaim['task'] as Map<String, dynamic>)['task_id'],
          'td-claim-high-tie-created',
        );
        final secondClaim = await _toolData(app, token, 'claim_next_task', {});
        expect(
          (secondClaim['task'] as Map<String, dynamic>)['task_id'],
          'td-claim-high-tie-created',
          reason: 'claim_next_task never changes state; it returns the same head',
        );
        final recordsAfter = (await app.db.select(app.db.records).get())
            .map((r) => '${r.id}:${r.rev}:${r.payloadJson}')
            .toList();
        final opsAfter = await app.db.select(app.db.syncOps).get();
        final seqAfter = (await app.db.select(app.db.revisions).get())
            .map((r) => r.seq)
            .toList();
        expect(recordsAfter, recordsBefore);
        expect(opsAfter.map((o) => o.opId), opsBefore.map((o) => o.opId));
        expect(seqAfter, seqBefore);

        // Completing the returned task advances the head in the documented
        // order: priority desc → due asc (none last) → created asc → id asc.
        for (final expectedId in [
          'td-claim-high-tie-created',
          'td-claim-high-soon',
          'td-claim-high-late',
          'td-claim-high-nodue',
          'td-claim-low',
        ]) {
          final data = await _toolData(app, token, 'claim_next_task', {});
          final task = data['task'] as Map<String, dynamic>;
          expect(task['task_id'], expectedId);
          expect(task['ai_autonomy'], 'autonomous');
          await _toolData(app, token, 'complete_task', {'task_id': expectedId});
        }
        final exhausted = await _toolData(app, token, 'claim_next_task', {});
        expect(exhausted['task'], isNull);
        expect(exhausted['skipped'], isEmpty);
      },
    );

    test(
      'skips completed, trashed, recurring, unjudged, human_required and other spaces',
      () async {
        Future<void> seedSpace(String slug, String name) => _seed(
          app,
          userId,
          'space-$slug',
          type: RecordType.space,
          fields: {
            'slug': slug,
            'name': name,
            'description': null,
            'kind': 'project',
            'color': '#5F7183',
            'deletedAt': null,
          },
        );
        await seedSpace('proj-a', 'Project A');
        await seedSpace('proj-b', 'Project B');

        await _seed(
          app,
          userId,
          'td-claim-done',
          type: RecordType.todo,
          fields: {
            'summary': 'Done already',
            'status': 'COMPLETED',
            'percentComplete': 100,
            'deletedAt': null,
            'aiAutonomy': 'autonomous',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-trashed',
          type: RecordType.todo,
          fields: {
            'summary': 'In trash',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': '2026-12-01T00:00:00.000000Z',
            'aiAutonomy': 'autonomous',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-recurring',
          type: RecordType.todo,
          fields: {
            'summary': 'Daily standup',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'rrule': 'FREQ=DAILY;COUNT=2',
            'recurrenceSpec': {
              'anchor': {
                'source': 'start',
                'valueType': 'dateTime',
                'value': '2030-01-07T10:00:00',
              },
              'timeZone': 'UTC',
              'rrule': 'FREQ=DAILY;COUNT=2',
            },
            'recurrenceRevision': 1,
            'recurrenceLegacyState': 'knownZoned',
            'deletedAt': null,
            'aiAutonomy': 'autonomous',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-unjudged',
          type: RecordType.todo,
          fields: {
            'summary': 'Not judged',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-human-2',
          type: RecordType.todo,
          fields: {
            'summary': 'Check on phone',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
            'aiAutonomy': 'human_required',
            'aiAutonomyReason': 'Needs a real device',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-human-1',
          type: RecordType.todo,
          fields: {
            'summary': 'Decide product copy',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
            'aiAutonomy': 'human_required',
            'aiAutonomyReason': 'Needs a product decision',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-other-space',
          type: RecordType.todo,
          fields: {
            ...autonomousTask('Project B autonomous'),
            'spaceId': 'proj-b',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-shared-autonomous',
          type: RecordType.todo,
          fields: {
            ...autonomousTask('Shared autonomous'),
            'spaceId': 'shared',
          },
        );
        await _seed(
          app,
          userId,
          'td-claim-session-autonomous',
          type: RecordType.todo,
          fields: autonomousTask('Session autonomous', priority: 2),
        );

        final personal = await _toolData(app, token, 'claim_next_task', {});
        expect(personal['session_space'], 'personal');
        expect((personal['task'] as Map)['task_id'], 'td-claim-session-autonomous');
        final skipped = personal['skipped'] as List;
        expect(skipped, hasLength(2));
        expect(
          skipped.map((s) => (s as Map)['task_id']).toSet(),
          {'td-claim-human-1', 'td-claim-human-2'},
        );
        final humanTwo = skipped
            .cast<Map<String, dynamic>>()
            .singleWhere((s) => s['task_id'] == 'td-claim-human-2');
        expect(humanTwo['title'], 'Check on phone');
        expect(humanTwo['reason'], 'Needs a real device');

        // The session-space view never leaks other spaces' tasks.
        final inA = await _toolDataInSpace(
          app,
          token,
          'proj-a',
          'claim_next_task',
          {},
        );
        expect(inA['session_space'], 'proj-a');
        expect(inA['task'], isNull);
        expect(inA['skipped'], isEmpty);

        final inB = await _toolDataInSpace(
          app,
          token,
          'proj-b',
          'claim_next_task',
          {},
        );
        expect((inB['task'] as Map)['task_id'], 'td-claim-other-space');
        expect(inB['skipped'], isEmpty);
      },
    );

    test('returns task null with skipped items and writes nothing', () async {
      await _seed(
        app,
        userId,
        'td-claim-only-human',
        type: RecordType.todo,
        fields: {
          'summary': 'Needs review',
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'deletedAt': null,
          'aiAutonomy': 'human_required',
          'aiAutonomyReason': 'Thesis review',
        },
      );
      final recordsBefore = (await app.db.select(app.db.records).get())
          .map((r) => '${r.id}:${r.rev}:${r.payloadJson}')
          .toList();
      final opsBefore = await app.db.select(app.db.syncOps).get();

      final data = await _toolData(app, token, 'claim_next_task', {});
      expect(data['task'], isNull);
      expect(data['session_space'], 'personal');
      final skipped = data['skipped'] as List;
      expect(skipped, hasLength(1));
      final item = skipped.single as Map<String, dynamic>;
      expect(item['task_id'], 'td-claim-only-human');
      expect(item['title'], 'Needs review');
      expect(item['reason'], 'Thesis review');

      final recordsAfter = (await app.db.select(app.db.records).get())
          .map((r) => '${r.id}:${r.rev}:${r.payloadJson}')
          .toList();
      final opsAfter = await app.db.select(app.db.syncOps).get();
      expect(recordsAfter, recordsBefore);
      expect(opsAfter.map((o) => o.opId), opsBefore.map((o) => o.opId));
      final stored = await _row(app, userId, 'td-claim-only-human');
      final payload = jsonDecode(stored!.payloadJson) as Map<String, dynamic>;
      expect(payload['status'], 'NEEDS-ACTION');
    });

    test('an empty account returns task null and empty skipped', () async {
      final data = await _toolData(app, token, 'claim_next_task', {});
      expect(data['task'], isNull);
      expect(data['skipped'], isEmpty);
      expect(data['session_space'], 'personal');
    });

    test(
      'returns an autonomous subtask even while its parent is still open',
      () async {
        await _seed(
          app,
          userId,
          'td-parent-decision',
          type: RecordType.todo,
          fields: {
            'summary': 'Decide sync direction',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
            'aiAutonomy': 'human_required',
            'aiAutonomyReason': 'Product decision',
          },
        );
        await _seed(
          app,
          userId,
          'td-child-autonomous',
          type: RecordType.todo,
          fields: {
            'summary': 'Implement WebDAV provider',
            'status': 'NEEDS-ACTION',
            'percentComplete': 0,
            'deletedAt': null,
            'aiAutonomy': 'autonomous',
            'aiAutonomyReason': 'Can be built locally',
            'parentSyncId': 'td-parent-decision',
          },
        );

        // The per-task judgement decides: an autonomous child under an open
        // decision or container parent is claimable, and the parent only shows
        // up in skipped as an open human_required item. There is no parent
        // blocking: container parents stay open while their children run.
        final data = await _toolData(app, token, 'claim_next_task', {});
        expect(
          (data['task'] as Map<String, dynamic>)['task_id'],
          'td-child-autonomous',
        );
        final skipped = data['skipped'] as List;
        expect(skipped, hasLength(1));
        expect(
          (skipped.single as Map<String, dynamic>)['task_id'],
          'td-parent-decision',
        );
        expect(data.containsKey('blocked'), isFalse);
      },
    );

    test('unknown session space reports SPACE_NOT_FOUND', () async {
      final payload = await _toolErrorInSpace(
        app,
        token,
        'missing-space',
        'claim_next_task',
        {},
      );
      expect(payload['code'], 'SPACE_NOT_FOUND');
    });
  });

  group('Astra fcd5 reminder validation', () {
    test(
      'create_event rejects past or current one-shot reminder with zero writes',
      () async {
        final start = now().add(const Duration(days: 1));
        final end = start.add(const Duration(hours: 1));
        final past = now().subtract(const Duration(hours: 1));

        final err = await _toolError(app, token, 'create_event', {
          'title': 'Should not be created',
          'start': iso(start),
          'end': iso(end),
          'reminder': iso(past),
        });
        expect(err['code'], 'invalid_params');
        expect(err['message'], contains('reminder'));
        expect(
          await _liveIds(app.db, userId: userId, type: RecordType.event),
          isEmpty,
        );
        expect(
          await _liveIds(app.db, userId: userId, type: RecordType.reminder),
          isEmpty,
        );
      },
    );

    test(
      'update_event rejects past one-shot reminder with zero writes, allows null and untouched past reminder, allows recurring',
      () async {
        final start = now().add(const Duration(days: 2));
        final end = start.add(const Duration(hours: 1));
        final past = now().subtract(const Duration(hours: 2));

        await _seed(
          app,
          userId,
          'ev-past-rem',
          type: RecordType.event,
          fields: {
            'summary': 'Original title',
            'startDt': iso(start),
            'endDt': iso(end),
            'isAllDay': false,
            'rrule': null,
            'deletedAt': null,
          },
        );
        await _seed(
          app,
          userId,
          'rem-past-ev',
          type: RecordType.reminder,
          fields: {
            'parentType': 'event',
            'parentSyncId': 'ev-past-rem',
            'triggerTime': iso(past),
            'isTriggered': false,
          },
        );

        // Editing unrelated field does not block existing past reminder.
        final edited = await _toolData(app, token, 'update_event', {
          'event_id': 'ev-past-rem',
          'title': 'Renamed title',
        });
        expect((edited['event'] as Map)['title'], 'Renamed title');

        // Explicitly passing a past one-shot reminder fails with zero writes.
        final err = await _toolError(app, token, 'update_event', {
          'event_id': 'ev-past-rem',
          'title': 'Must not persist',
          'reminder': iso(now().subtract(const Duration(minutes: 10))),
        });
        expect(err['code'], 'invalid_params');
        expect(err['message'], contains('reminder'));
        final row = await _row(app, userId, 'ev-past-rem');
        expect(
          (jsonDecode(row!.payloadJson) as Map<String, dynamic>)['summary'],
          'Renamed title',
        );

        // Passing recurrence alongside past reminder is allowed.
        final rec = await _toolData(app, token, 'update_event', {
          'event_id': 'ev-past-rem',
          'recurrence': {'freq': 'DAILY'},
          'reminder': iso(past),
        });
        expect((rec['event'] as Map)['recurrence'], isNotNull);

        // Passing null clears the reminder even on a non-recurring event.
        final cleared = await _toolData(app, token, 'update_event', {
          'event_id': 'ev-past-rem',
          'recurrence': null,
          'reminder': null,
        });
        expect((cleared['event'] as Map)['reminders'], isEmpty);
      },
    );

    test(
      'create_task and update_task enforce one-shot future reminder with zero writes',
      () async {
        final past = now().subtract(const Duration(hours: 1));
        final err = await _toolError(app, token, 'create_task', {
          'title': 'Past alarm task',
          'reminder': iso(past),
        });
        expect(err['code'], 'invalid_params');
        expect(err['message'], contains('reminder'));
        expect(
          await _liveIds(app.db, userId: userId, type: RecordType.todo),
          isEmpty,
        );
        expect(
          await _liveIds(app.db, userId: userId, type: RecordType.reminder),
          isEmpty,
        );

        // Recurring task allows past first reminder trigger.
        final recCreated = await _toolData(app, token, 'create_task', {
          'title': 'Recurring task',
          'recurrence': {'freq': 'DAILY'},
          'reminder': iso(past),
        });
        final recId = (recCreated['task'] as Map)['task_id'] as String;
        expect((recCreated['task'] as Map)['reminders'], hasLength(1));

        // Clearing recurrence while passing past reminder rejects with zero writes.
        final clearErr = await _toolError(app, token, 'update_task', {
          'task_id': recId,
          'title': 'Should not update',
          'recurrence': null,
          'reminder': iso(past),
        });
        expect(clearErr['code'], 'invalid_params');
        expect(clearErr['message'], contains('reminder'));
        final afterErr = await _row(app, userId, recId);
        expect(
          (jsonDecode(afterErr!.payloadJson) as Map<String, dynamic>)['summary'],
          'Recurring task',
        );

        // Clearing reminder with null succeeds.
        final cleared = await _toolData(app, token, 'update_task', {
          'task_id': recId,
          'recurrence': null,
          'reminder': null,
        });
        expect((cleared['task'] as Map)['reminders'], isEmpty);

        // Editing unrelated field on a task with an existing historical past
        // reminder succeeds without blocking.
        await _seed(
          app,
          userId,
          'rem-past-td',
          type: RecordType.reminder,
          fields: {
            'parentType': 'todo',
            'parentSyncId': recId,
            'triggerTime': iso(past),
            'isTriggered': false,
          },
        );
        final edited = await _toolData(app, token, 'update_task', {
          'task_id': recId,
          'title': 'Renamed with historical reminder',
        });
        expect(
          (edited['task'] as Map)['title'],
          'Renamed with historical reminder',
        );
      },
    );
  });

  group('SB-09 recurrence group sync and dueHasTime', () {
    test(
      'update_task and snooze_task sync recurrenceSpec group and dueHasTime',
      () async {
        const taskId = 'td-sb09-rec';
        await _seed(
          app,
          userId,
          taskId,
          type: RecordType.todo,
          fields: {
            'summary': 'Standup prep',
            'status': 'NEEDS-ACTION',
            'dueDate': '2035-05-01T00:00:00.000000Z',
            'dueHasTime': false,
            'rrule': 'FREQ=DAILY;COUNT=5',
            'recurrenceSpec': {
              'anchor': {
                'source': 'due',
                'valueType': 'date',
                'value': '2035-05-01',
              },
              'timeZone': 'Asia/Shanghai',
              'rrule': 'FREQ=DAILY;COUNT=5',
            },
            'recurrenceRevision': 1,
            'recurrenceLegacyState': 'knownZoned',
            'createdBy': 'agent',
            'lastModifiedBy': 'agent',
          },
        );

        // Update timed due via update_task — no WRITE_CONFLICT, dueHasTime=true.
        final updatedDue = await _toolData(app, token, 'update_task', {
          'task_id': taskId,
          'due': '2035-05-02T09:30:00Z',
        });
        expect(
          (updatedDue['task'] as Map)['due'],
          '2035-05-02T09:30:00.000000Z',
        );
        var row = await _row(app, userId, taskId);
        var payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
        expect(payload['dueHasTime'], isTrue);
        expect(payload['recurrenceRevision'], 2);
        expect(
          (payload['recurrenceSpec'] as Map)['anchor']['valueType'],
          'dateTime',
        );

        // Snooze to a new timed instant — no WRITE_CONFLICT.
        final snoozed = await _toolData(app, token, 'snooze_task', {
          'task_id': taskId,
          'until': '2035-05-03T14:15:00Z',
        });
        expect(
          (snoozed['task'] as Map)['due'],
          '2035-05-03T14:15:00.000000Z',
        );
        row = await _row(app, userId, taskId);
        payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
        expect(payload['dueHasTime'], isTrue);
        expect(payload['recurrenceRevision'], 3);

        // Update recurrence rule — no WRITE_CONFLICT.
        await _toolData(app, token, 'update_task', {
          'task_id': taskId,
          'recurrence': {'freq': 'WEEKLY', 'interval': 2},
        });
        row = await _row(app, userId, taskId);
        payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
        expect(payload['rrule'], 'FREQ=WEEKLY;INTERVAL=2');
        expect(payload['recurrenceRevision'], 4);
        expect(
          (payload['recurrenceSpec'] as Map)['rrule'],
          'FREQ=WEEKLY;INTERVAL=2',
        );

        // Clear recurrence and due — clears recurrence group and dueHasTime.
        await _toolData(app, token, 'update_task', {
          'task_id': taskId,
          'recurrence': null,
          'due': null,
        });
        row = await _row(app, userId, taskId);
        payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
        expect(payload['rrule'], isNull);
        expect(payload['recurrenceSpec'], isNull);
        expect(payload['recurrenceLegacyState'], isNull);
        expect(payload['recurrenceRevision'], 5);
        expect(payload['dueDate'], isNull);
        expect(payload['dueHasTime'], isNull);
      },
    );

    test('update_task clears unknownLegacy recurrence cleanly', () async {
      const taskId = 'td-sb09-legacy';
      await _seed(
        app,
        userId,
        taskId,
        type: RecordType.todo,
        fields: {
          'summary': 'Legacy recurring',
          'status': 'NEEDS-ACTION',
          'rrule': 'FREQ=DAILY',
          'createdBy': 'agent',
          'lastModifiedBy': 'agent',
        },
      );
      await _toolData(app, token, 'update_task', {
        'task_id': taskId,
        'recurrence': null,
      });
      final row = await _row(app, userId, taskId);
      final payload = jsonDecode(row!.payloadJson) as Map<String, dynamic>;
      expect(payload['rrule'], isNull);
      expect(payload['recurrenceLegacyState'], isNull);
    });

    test(
      'create_task, update_task and snooze_task write explicit dueHasTime for timed midnight and date-only inputs',
      () async {
        // Explicit timezone midnight (+08:00) is a timed instant, never date-only.
        final timedCreated = await _toolData(app, token, 'create_task', {
          'title': 'Midnight Shanghai',
          'due': '2026-12-30T00:00:00+08:00',
        });
        final timedId = (timedCreated['task'] as Map)['task_id'] as String;
        var timedRow = await _row(app, userId, timedId);
        var timedPayload =
            jsonDecode(timedRow!.payloadJson) as Map<String, dynamic>;
        expect(timedPayload['dueDate'], '2026-12-29T16:00:00.000000Z');
        expect(timedPayload['dueHasTime'], isTrue);

        // Date-only creation writes dueHasTime=false explicitly.
        final dateOnlyCreated = await _toolData(app, token, 'create_task', {
          'title': 'Date only task',
          'due': '2026-12-30',
        });
        final dateOnlyId =
            (dateOnlyCreated['task'] as Map)['task_id'] as String;
        var dateOnlyRow = await _row(app, userId, dateOnlyId);
        var dateOnlyPayload =
            jsonDecode(dateOnlyRow!.payloadJson) as Map<String, dynamic>;
        expect(dateOnlyPayload['dueDate'], '2026-12-30T00:00:00.000000Z');
        expect(dateOnlyPayload['dueHasTime'], isFalse);

        // update_task flips between timed midnight (UTC & +08:00), date-only, and null.
        await _toolData(app, token, 'update_task', {
          'task_id': dateOnlyId,
          'due': '2026-12-31T00:00:00Z',
        });
        dateOnlyRow = await _row(app, userId, dateOnlyId);
        dateOnlyPayload =
            jsonDecode(dateOnlyRow!.payloadJson) as Map<String, dynamic>;
        expect(dateOnlyPayload['dueDate'], '2026-12-31T00:00:00.000000Z');
        expect(dateOnlyPayload['dueHasTime'], isTrue);

        await _toolData(app, token, 'update_task', {
          'task_id': dateOnlyId,
          'due': '2026-12-31',
        });
        dateOnlyRow = await _row(app, userId, dateOnlyId);
        dateOnlyPayload =
            jsonDecode(dateOnlyRow!.payloadJson) as Map<String, dynamic>;
        expect(dateOnlyPayload['dueHasTime'], isFalse);

        await _toolData(app, token, 'update_task', {
          'task_id': dateOnlyId,
          'due': null,
        });
        dateOnlyRow = await _row(app, userId, dateOnlyId);
        dateOnlyPayload =
            jsonDecode(dateOnlyRow!.payloadJson) as Map<String, dynamic>;
        expect(dateOnlyPayload['dueDate'], isNull);
        expect(dateOnlyPayload['dueHasTime'], isNull);

        // snooze_task keeps the same explicit dueHasTime contract.
        await _toolData(app, token, 'snooze_task', {
          'task_id': timedId,
          'until': '2027-01-02',
        });
        timedRow = await _row(app, userId, timedId);
        timedPayload =
            jsonDecode(timedRow!.payloadJson) as Map<String, dynamic>;
        expect(timedPayload['dueDate'], '2027-01-02T00:00:00.000000Z');
        expect(timedPayload['dueHasTime'], isFalse);

        await _toolData(app, token, 'snooze_task', {
          'task_id': timedId,
          'until': '2027-01-02T00:00:00+08:00',
        });
        timedRow = await _row(app, userId, timedId);
        timedPayload =
            jsonDecode(timedRow!.payloadJson) as Map<String, dynamic>;
        expect(timedPayload['dueDate'], '2027-01-01T16:00:00.000000Z');
        expect(timedPayload['dueHasTime'], isTrue);
      },
    );
  });

  group('SB-15 space-first pagination in search and list_trash', () {
    test(
      'search and list_trash do not return empty pages due to cross-space rows',
      () async {
        await _seed(
          app,
          userId,
          'sp-other',
          type: RecordType.space,
          fields: {'slug': 'other', 'name': 'Other'},
        );
        // Seed 60 tasks in "other" with lexically smaller IDs than "personal".
        for (var i = 0; i < 60; i++) {
          final id = 'a-other-${i.toString().padLeft(3, '0')}';
          await _seed(
            app,
            userId,
            id,
            type: RecordType.todo,
            fields: {
              'summary': 'Needle item $i',
              'status': 'NEEDS-ACTION',
              'spaceId': 'other',
              'deletedAt': i < 55 ? iso(now().subtract(const Duration(hours: 1))) : null,
            },
          );
        }
        await _seed(
          app,
          userId,
          'z-personal-live',
          type: RecordType.todo,
          fields: {
            'summary': 'Needle personal live',
            'status': 'NEEDS-ACTION',
            'spaceId': 'personal',
          },
        );
        await _seed(
          app,
          userId,
          'z-personal-trash',
          type: RecordType.todo,
          fields: {
            'summary': 'Needle personal trash',
            'status': 'NEEDS-ACTION',
            'spaceId': 'personal',
            'deletedAt': iso(now().subtract(const Duration(hours: 1))),
          },
        );

        final search = await _toolData(app, token, 'search', {
          'query': 'Needle',
          'limit': 5,
        });
        expect(
          (search['results'] as List).map((r) => r['task_id']),
          ['z-personal-live'],
        );

        final trash = await _toolData(app, token, 'list_trash', {'limit': 5});
        expect(
          (trash['items'] as List).map((i) => i['id']),
          ['z-personal-trash'],
        );
      },
    );
  });

  group('SB-16 malformed task_instance_state safety', () {
    test('list_task_occurrences skips malformed state without TypeError',
        () async {
      const taskId = 'td-sb16';
      await _seed(
        app,
        userId,
        taskId,
        type: RecordType.todo,
        fields: {
          'summary': 'Check',
          'status': 'NEEDS-ACTION',
          'rrule': 'FREQ=DAILY;COUNT=2',
          'recurrenceSpec': {
            'anchor': {
              'source': 'start',
              'valueType': 'date',
              'value': '2035-05-01',
            },
            'timeZone': 'UTC',
            'rrule': 'FREQ=DAILY;COUNT=2',
          },
          'recurrenceRevision': 1,
          'recurrenceLegacyState': 'knownZoned',
        },
      );
      final malformedId = taskInstanceStateRecordId(taskId, 'v2:DATE:2035-05-01');
      await app.db.into(app.db.records).insert(
            RecordRow(
              userId: userId,
              id: malformedId,
              type: RecordType.taskInstanceState.wireName,
              payloadJson: jsonEncode({'occurrenceId': 123, 'status': 'completed'}),
              rev: 1,
              deleted: false,
              serverTs: now(),
              seq: 999,
              lastOpId: 'bad',
            ),
          );

      final data = await _toolData(app, token, 'list_task_occurrences', {
        'task_id': taskId,
        'from': '2035-05-01T00:00:00Z',
        'to': '2035-05-03T00:00:00Z',
      });
      final occurrences = data['occurrences'] as List;
      expect(occurrences, hasLength(2));
      expect(occurrences.first['status'], 'pending');
    });
  });

  group('SB-19 occurrence validation and trash cascade', () {
    test('complete_task and reopen_task reject malformed or foreign occurrence_id',
        () async {
      const taskId = 'td-sb19-rec';
      await _seed(
        app,
        userId,
        taskId,
        type: RecordType.todo,
        fields: {
          'summary': 'Habit',
          'status': 'NEEDS-ACTION',
          'rrule': 'FREQ=DAILY;COUNT=2',
          'recurrenceSpec': {
            'anchor': {
              'source': 'start',
              'valueType': 'date',
              'value': '2035-05-01',
            },
            'timeZone': 'UTC',
            'rrule': 'FREQ=DAILY;COUNT=2',
          },
          'recurrenceRevision': 1,
          'recurrenceLegacyState': 'knownZoned',
        },
      );

      for (final bad in ['not-an-occurrence', 'v2:DATE:2035-05-10']) {
        final completeErr = await _toolError(app, token, 'complete_task', {
          'task_id': taskId,
          'occurrence_id': bad,
        });
        expect(completeErr['code'], 'invalid_params');

        final reopenErr = await _toolError(app, token, 'reopen_task', {
          'task_id': taskId,
          'occurrence_id': bad,
        });
        expect(reopenErr['code'], 'invalid_params');
      }
    });

    test('trash_task cascades soft delete to subtasks and guards against cycles',
        () async {
      await _seed(
        app,
        userId,
        'td-parent',
        type: RecordType.todo,
        fields: {
          'summary': 'Parent',
          'status': 'NEEDS-ACTION',
          'parentSyncId': 'td-grandchild', // cycle!
          'createdBy': 'agent',
          'lastModifiedBy': 'agent',
        },
      );
      await _seed(
        app,
        userId,
        'td-child',
        type: RecordType.todo,
        fields: {
          'summary': 'Child',
          'status': 'NEEDS-ACTION',
          'parentSyncId': 'td-parent',
          'createdBy': 'agent',
          'lastModifiedBy': 'agent',
        },
      );
      await _seed(
        app,
        userId,
        'td-grandchild',
        type: RecordType.todo,
        fields: {
          'summary': 'Grandchild',
          'status': 'NEEDS-ACTION',
          'parentSyncId': 'td-child',
          'createdBy': 'agent',
          'lastModifiedBy': 'agent',
        },
      );

      final result = await _toolData(app, token, 'trash_task', {
        'task_id': 'td-parent',
      });
      expect(result['trashed'], isTrue);
      expect(
        (result['trashed_subtask_ids'] as List).toSet(),
        {'td-child', 'td-grandchild'},
      );
      final live = await _liveIds(app.db, userId: userId, type: RecordType.todo);
      expect(live, isEmpty);
      final trashed = await _liveIds(
        app.db,
        userId: userId,
        type: RecordType.todo,
        trashedOnly: true,
      );
      expect(trashed.toSet(), {'td-parent', 'td-child', 'td-grandchild'});
    });
  });

  group('SB-10a and SB-10b timezone-aware date-only handling', () {
    test(
      'list_tasks today/overdue/upcoming handle 00:00Z date-only tasks across zones',
      () async {
        tzdata.initializeTimeZones();
        final utcNow = now();
        final nyZone = tz.getLocation('America/New_York');
        final nyNow = tz.TZDateTime.from(utcNow, nyZone);
        final nyTodayDate = DateTime.utc(nyNow.year, nyNow.month, nyNow.day);

        final shZone = tz.getLocation('Asia/Shanghai');
        final shNow = tz.TZDateTime.from(utcNow, shZone);
        final shTodayDate = DateTime.utc(shNow.year, shNow.month, shNow.day);
        final shYesterdayDate = shTodayDate.subtract(const Duration(days: 1));
        final shTomorrowDate = shTodayDate.add(const Duration(days: 1));

        await _seed(
          app,
          userId,
          'td-ny-today-dateonly',
          type: RecordType.todo,
          fields: {
            'summary': 'NY today date-only',
            'dueDate': iso(nyTodayDate),
            'dueHasTime': false,
            'status': 'NEEDS-ACTION',
          },
        );
        await _seed(
          app,
          userId,
          'td-sh-today-dateonly',
          type: RecordType.todo,
          fields: {
            'summary': 'SH today date-only',
            'dueDate': iso(shTodayDate),
            'dueHasTime': false,
            'status': 'NEEDS-ACTION',
          },
        );
        await _seed(
          app,
          userId,
          'td-sh-yesterday-dateonly',
          type: RecordType.todo,
          fields: {
            'summary': 'SH yesterday date-only',
            'dueDate': iso(shYesterdayDate),
            'dueHasTime': false,
            'status': 'NEEDS-ACTION',
          },
        );
        await _seed(
          app,
          userId,
          'td-sh-tomorrow-dateonly',
          type: RecordType.todo,
          fields: {
            'summary': 'SH tomorrow date-only',
            'dueDate': iso(shTomorrowDate),
            'dueHasTime': false,
            'status': 'NEEDS-ACTION',
          },
        );

        final nyToday = await _toolData(app, token, 'list_tasks', {
          'filter': 'today',
          'timezone': 'America/New_York',
        });
        expect(
          (nyToday['tasks'] as List).map((t) => t['task_id']),
          contains('td-ny-today-dateonly'),
        );

        final nyUpcoming = await _toolData(app, token, 'list_tasks', {
          'filter': 'upcoming',
          'timezone': 'America/New_York',
        });
        expect(
          (nyUpcoming['tasks'] as List).map((t) => t['task_id']),
          contains('td-ny-today-dateonly'),
        );

        final shOverdue = await _toolData(app, token, 'list_tasks', {
          'filter': 'overdue',
          'timezone': 'Asia/Shanghai',
        });
        final shOverdueIds = (shOverdue['tasks'] as List)
            .map((t) => t['task_id'])
            .toSet();
        expect(shOverdueIds, contains('td-sh-yesterday-dateonly'));
        expect(shOverdueIds, isNot(contains('td-sh-today-dateonly')));

        final shUpcoming = await _toolData(app, token, 'list_tasks', {
          'filter': 'upcoming',
          'timezone': 'Asia/Shanghai',
        });
        final shUpcomingIds = (shUpcoming['tasks'] as List)
            .map((t) => t['task_id'])
            .toSet();
        expect(shUpcomingIds, contains('td-sh-today-dateonly'));
        expect(shUpcomingIds, contains('td-sh-tomorrow-dateonly'));
        expect(shUpcomingIds, isNot(contains('td-sh-yesterday-dateonly')));
      },
    );

    test(
      'list_task_occurrences converts UTC window via spec.timeZone for date anchors',
      () async {
        const taskId = 'td-sb10b-date';
        await _seed(
          app,
          userId,
          taskId,
          type: RecordType.todo,
          fields: {
            'summary': 'Daily SH',
            'status': 'NEEDS-ACTION',
            'rrule': 'FREQ=DAILY;COUNT=10',
            'recurrenceSpec': {
              'anchor': {
                'source': 'due',
                'valueType': 'date',
                'value': '2035-05-01',
              },
              'timeZone': 'Asia/Shanghai',
              'rrule': 'FREQ=DAILY;COUNT=10',
            },
            'recurrenceRevision': 1,
            'recurrenceLegacyState': 'knownZoned',
          },
        );
        // [2035-05-01 00:00+08:00, 2035-05-03 00:00+08:00) in UTC is
        // [2035-04-30T16:00Z, 2035-05-02T16:00Z).
        final data = await _toolData(app, token, 'list_task_occurrences', {
          'task_id': taskId,
          'from': '2035-04-30T16:00:00Z',
          'to': '2035-05-02T16:00:00Z',
        });
        final occurrences = data['occurrences'] as List;
        expect(
          occurrences.map((o) => o['occurrence_id']),
          ['v2:DATE:2035-05-01', 'v2:DATE:2035-05-02'],
        );
      },
    );
  });

  group('agent dispatch leases and efficiency evaluation', () {
    Map<String, Object?> autoTask(
      String title, {
      int priority = 1,
      int? effortMinutes,
      String spaceId = 'personal',
      String? due,
      String createdAt = '2026-12-01T00:00:00.000000Z',
    }) => {
      'summary': title,
      'status': 'NEEDS-ACTION',
      'priority': priority,
      'percentComplete': 0,
      'effortMinutes': effortMinutes,
      'spaceId': spaceId,
      'dueDate': due,
      'createdAt': createdAt,
      'deletedAt': null,
      'aiAutonomy': 'autonomous',
    };

    String scopedToken(String uid, String scope) =>
        app.auth.issueAccessToken(uid, scope: scope);

    Future<void> seedRun(
      String id, {
      required String todoSyncId,
      required String agentName,
      String? modelId = 'deepseek-slow',
      String spaceId = 'personal',
      List<String> tags = const [],
      int? effortMinutes = 30,
      double? actualMinutes = 15,
      String status = 'completed',
      DateTime? startedAt,
      DateTime? endedAt,
    }) {
      final start = (startedAt ?? now().subtract(const Duration(hours: 2))).toUtc();
      final end = status == 'running'
          ? null
          : (endedAt ?? now().subtract(const Duration(hours: 1))).toUtc();
      return _seed(
        app,
        userId,
        id,
        type: RecordType.agentRun,
        fields: {
          'todoSyncId': todoSyncId,
          'todoId': null,
          'claimToken': 'tok-$id',
          'agentName': agentName,
          'modelId': modelId,
          'spaceId': spaceId,
          'tagsJson': jsonEncode(tags),
          'effortMinutesSnapshot': effortMinutes,
          'actualMinutes': actualMinutes,
          'status': status,
          'outcomeNotes': null,
          'startedAt': iso(start),
          'leaseExpiresAt': iso(start.add(const Duration(minutes: 15))),
          'endedAt': end == null ? null : iso(end),
          'updatedAt': iso(end ?? start),
        },
      );
    }

    test('dynamic scope gate keeps preview read-only and requires mcp:write to lock', () async {
      await _seed(app, userId, 'td-scope-1', type: RecordType.todo, fields: autoTask('Scope task'));
      final readOnlyTok = scopedToken(userId, mcpScopeRead);
      final readWriteTok = scopedToken(userId, mcpScopeFull);

      // Omitting agent_name stays read-only under mcp:read.
      final peek = await _toolData(app, readOnlyTok, 'claim_next_task', {});
      expect((peek['task'] as Map)['task_id'], 'td-scope-1');
      expect(peek['claim'], isNull);

      // dry_run: true stays read-only even when agent_name is passed.
      final dry = await _toolData(app, readOnlyTok, 'claim_next_task', {
        'agent_name': 'codex',
        'model_id': 'deepseek-slow',
        'dry_run': true,
      });
      expect((dry['task'] as Map)['task_id'], 'td-scope-1');
      expect(dry['claim'], isNull);

      // Locking claim requires mcp:write.
      final denied = await _toolError(app, readOnlyTok, 'claim_next_task', {
        'agent_name': 'codex',
        'model_id': 'deepseek-slow',
      });
      expect(denied['code'], mcpCodeForbiddenScope);

      // Succeeds with mcp:read mcp:write.
      final claimed = await _toolData(app, readWriteTok, 'claim_next_task', {
        'agent_name': 'codex',
        'model_id': 'deepseek-slow',
        'lease_seconds': 300,
      });
      final claim = claimed['claim'] as Map<String, dynamic>;
      expect(claim['claim_token'], isA<String>());
      expect(claim['lease_seconds'], 300);
      expect(claim['run_id'], isA<String>());
    });

    test('taskJson, get_task, list_tasks, and leased never leak claim_token', () async {
      await _seed(app, userId, 'td-secret-1', type: RecordType.todo, fields: autoTask('Secret token task', priority: 5));
      await _seed(app, userId, 'td-secret-2', type: RecordType.todo, fields: autoTask('Next task', priority: 1));

      final claimed = await _toolData(app, token, 'claim_next_task', {
        'agent_name': 'codex',
        'model_id': 'gemini-helium',
      });
      final claimToken = (claimed['claim'] as Map)['claim_token'] as String;
      final claimedTask = claimed['task'] as Map<String, dynamic>;
      expect(jsonEncode(claimedTask), isNot(contains(claimToken)));
      expect(claimedTask.containsKey('claim_token'), isFalse);
      final activeClaim = claimedTask['active_claim'] as Map<String, dynamic>;
      expect(activeClaim['agent_name'], 'codex');
      expect(activeClaim['model_id'], 'gemini-helium');
      expect(activeClaim['is_expired'], isFalse);

      final fetched = await _toolData(app, token, 'get_task', {'task_id': 'td-secret-1'});
      expect(jsonEncode(fetched), isNot(contains(claimToken)));
      expect((fetched['task'] as Map)['active_claim'], isNotNull);

      final listed = await _toolData(app, token, 'list_tasks', {'space': 'personal'});
      expect(jsonEncode(listed), isNot(contains(claimToken)));

      final secondPeek = await _toolData(app, token, 'claim_next_task', {});
      expect((secondPeek['task'] as Map)['task_id'], 'td-secret-2');
      final leased = secondPeek['leased'] as List;
      expect(leased, hasLength(1));
      expect(jsonEncode(leased), isNot(contains(claimToken)));
    });

    test('concurrent double-claim prevents colliding on the same task', () async {
      await _seed(app, userId, 'td-race-1', type: RecordType.todo, fields: autoTask('Single task'));

      final results = await Future.wait([
        _toolData(app, token, 'claim_next_task', {'agent_name': 'agent-a'}),
        _toolData(app, token, 'claim_next_task', {'agent_name': 'agent-b'}),
      ]);
      final winners = results.where((r) => r['task'] != null).toList();
      final losers = results.where((r) => r['task'] == null).toList();
      expect(winners, hasLength(1));
      expect(losers, hasLength(1));
      expect((winners.single['task'] as Map)['task_id'], 'td-race-1');
    });

    test('auto-reclaims expired leases and marks previous agent_run expired', () async {
      final pastStart = now().subtract(const Duration(minutes: 30));
      final pastExpiry = now().subtract(const Duration(minutes: 5));
      await _seed(
        app,
        userId,
        'td-expired',
        type: RecordType.todo,
        fields: {
          ...autoTask('Expired lease task'),
          'claimedByAgent': 'old-agent',
          'claimedByModel': 'old-model',
          'claimToken': 'expired-tok-1',
          'claimedAt': iso(pastStart),
          'claimExpiresAt': iso(pastExpiry),
        },
      );
      await _seed(
        app,
        userId,
        'run-expired-1',
        type: RecordType.agentRun,
        fields: {
          'todoSyncId': 'td-expired',
          'todoId': null,
          'claimToken': 'expired-tok-1',
          'agentName': 'old-agent',
          'modelId': 'old-model',
          'spaceId': 'personal',
          'tagsJson': '[]',
          'effortMinutesSnapshot': null,
          'actualMinutes': null,
          'status': 'running',
          'outcomeNotes': null,
          'startedAt': iso(pastStart),
          'leaseExpiresAt': iso(pastExpiry),
          'endedAt': null,
          'updatedAt': iso(pastStart),
        },
      );

      final claimed = await _toolData(app, token, 'claim_next_task', {
        'agent_name': 'new-agent',
        'model_id': 'new-model',
      });
      expect(claimed['reclaimed_task_ids'], ['td-expired']);
      expect((claimed['task'] as Map)['task_id'], 'td-expired');
      expect((claimed['claim'] as Map)['agent_name'], 'new-agent');

      final oldRunRow = await _row(app, userId, 'run-expired-1');
      final oldRunPayload = jsonDecode(oldRunRow!.payloadJson) as Map<String, dynamic>;
      expect(oldRunPayload['status'], 'expired');
      expect(oldRunPayload['endedAt'], isNotNull);
    });

    test('heartbeat extends active lease and rejects invalid/expired tokens', () async {
      await _seed(app, userId, 'td-hb', type: RecordType.todo, fields: autoTask('Heartbeat task'));
      final claimed = await _toolData(app, token, 'claim_next_task', {
        'agent_name': 'codex',
        'lease_seconds': 120,
      });
      final claimToken = (claimed['claim'] as Map)['claim_token'] as String;
      final runId = (claimed['claim'] as Map)['run_id'] as String;
      final originalExpiry = DateTime.parse(
        (claimed['claim'] as Map)['claim_expires_at'] as String,
      );

      final wrong = await _toolError(app, token, 'heartbeat_task_claim', {
        'task_id': 'td-hb',
        'claim_token': 'wrong-token',
      });
      expect(wrong['code'], mcpCodeClaimInvalidToken);

      final hb = await _toolData(app, token, 'heartbeat_task_claim', {
        'task_id': 'td-hb',
        'claim_token': claimToken,
        'lease_seconds': 1800,
      });
      final newExpiry = DateTime.parse(hb['claim_expires_at'] as String);
      expect(newExpiry.isAfter(originalExpiry), isTrue);

      final runRow = await _row(app, userId, runId);
      final runPayload = jsonDecode(runRow!.payloadJson) as Map<String, dynamic>;
      expect(DateTime.parse(runPayload['leaseExpiresAt'] as String), newExpiry);

      // Force expiry in DB and confirm heartbeat refuses to resurrect it.
      await _seed(
        app,
        userId,
        'td-hb',
        type: RecordType.todo,
        baseRev: 2,
        fields: {
          'claimedAt': iso(now().subtract(const Duration(minutes: 20))),
          'claimExpiresAt': iso(now().subtract(const Duration(seconds: 5))),
        },
      );
      final expired = await _toolError(app, token, 'heartbeat_task_claim', {
        'task_id': 'td-hb',
        'claim_token': claimToken,
      });
      expect(expired['code'], mcpCodeClaimExpired);
    });

    test('release_task_claim supports voluntary release, failed/blocked, and force release', () async {
      await _seed(app, userId, 'td-rel', type: RecordType.todo, fields: autoTask('Release task'));

      // Voluntary failed release.
      final first = await _toolData(app, token, 'claim_next_task', {'agent_name': 'codex'});
      final tok1 = (first['claim'] as Map)['claim_token'] as String;
      final run1 = (first['claim'] as Map)['run_id'] as String;

      final released = await _toolData(app, token, 'release_task_claim', {
        'task_id': 'td-rel',
        'claim_token': tok1,
        'status': 'failed',
        'outcome_notes': 'compile error',
        'actual_minutes': 4.5,
      });
      expect(released['status'], 'failed');
      expect(released['run_id'], run1);
      expect(released['actual_minutes'], 4.5);

      // Re-using old token reports CLAIM_EXPIRED.
      final reused = await _toolError(app, token, 'release_task_claim', {
        'task_id': 'td-rel',
        'claim_token': tok1,
      });
      expect(reused['code'], mcpCodeClaimExpired);

      // Re-claim and test force release guard.
      final second = await _toolData(app, token, 'claim_next_task', {'agent_name': 'claude'});
      final run2 = (second['claim'] as Map)['run_id'] as String;

      final needConfirm = await _toolError(app, token, 'release_task_claim', {
        'task_id': 'td-rel',
        'force': true,
      });
      expect(needConfirm['code'], mcpCodeConfirmationRequired);

      final forced = await _toolData(app, token, 'release_task_claim', {
        'task_id': 'td-rel',
        'force': true,
        'confirm': true,
        'reason': 'stuck agent',
      });
      expect(forced['status'], 'force_released');
      expect(forced['run_id'], run2);

      final todoRow = await _row(app, userId, 'td-rel');
      final todoPayload = jsonDecode(todoRow!.payloadJson) as Map<String, dynamic>;
      expect(todoPayload['claimedByAgent'], isNull);
      expect(todoPayload['claimToken'], isNull);
      expect(todoPayload['status'], 'NEEDS-ACTION');
    });

    test('complete_task enforces claim_token, settles agent_run, and handles errors', () async {
      await _seed(
        app,
        userId,
        'td-comp',
        type: RecordType.todo,
        fields: autoTask('Complete with lease', effortMinutes: 60),
      );
      final claimed = await _toolData(app, token, 'claim_next_task', {
        'agent_name': 'codex',
        'model_id': 'deepseek-slow',
      });
      final claimToken = (claimed['claim'] as Map)['claim_token'] as String;

      // Without token → CLAIM_CONFLICT (must not leak claim_token).
      final noTok = await _toolError(app, token, 'complete_task', {'task_id': 'td-comp'});
      expect(noTok['code'], mcpCodeClaimConflict);
      expect(jsonEncode(noTok), isNot(contains(claimToken)));

      // Wrong token → CLAIM_CONFLICT.
      final wrongTok = await _toolError(app, token, 'complete_task', {
        'task_id': 'td-comp',
        'claim_token': 'bad-tok',
      });
      expect(wrongTok['code'], mcpCodeClaimConflict);

      // Matching token with explicit actual_minutes settles run and clears lease.
      final done = await _toolData(app, token, 'complete_task', {
        'task_id': 'td-comp',
        'claim_token': claimToken,
        'actual_minutes': 20,
        'outcome_notes': 'shipped cleanly',
      });
      final task = done['task'] as Map<String, dynamic>;
      expect(task['status'], 'COMPLETED');
      expect(task.containsKey('active_claim'), isFalse);
      final run = done['run'] as Map<String, dynamic>;
      expect(run['status'], 'completed');
      expect(run['actual_minutes'], 20.0);
      expect(run['effort_minutes'], 60);
      expect(run['efficiency'], closeTo(3.0, 1e-9));

      // Re-using completed token reports CLAIM_EXPIRED.
      final replayErr = await _toolError(app, token, 'complete_task', {
        'task_id': 'td-comp',
        'claim_token': claimToken,
      });
      expect(replayErr['code'], mcpCodeClaimExpired);

      // Unknown token on an unlocked task reports CLAIM_INVALID_TOKEN.
      await _seed(app, userId, 'td-unlock', type: RecordType.todo, fields: autoTask('Unlocked'));
      final badTokUnlock = await _toolError(app, token, 'complete_task', {
        'task_id': 'td-unlock',
        'claim_token': 'never-issued',
      });
      expect(badTokUnlock['code'], mcpCodeClaimInvalidToken);

      // Force override completes an actively leased task.
      final claimed2 = await _toolData(app, token, 'claim_next_task', {'agent_name': 'other'});
      expect((claimed2['task'] as Map)['task_id'], 'td-unlock');
      final forced = await _toolData(app, token, 'complete_task', {
        'task_id': 'td-unlock',
        'force': true,
      });
      expect((forced['task'] as Map)['status'], 'COMPLETED');
      expect((forced['run'] as Map)['actual_minutes'], greaterThanOrEqualTo(0.1));
    });

    test('get_agent_efficiency aggregates weighted efficiency and tiered recommendations', () async {
      await _seed(
        app,
        userId,
        'space-backend-svc',
        type: RecordType.space,
        fields: {
          'slug': 'backend',
          'name': 'Backend',
          'description': null,
          'kind': 'project',
          'color': '#5F7183',
          'deletedAt': null,
        },
      );

      // Empty account: never fabricates a score.
      final emptyTask = await _toolData(app, token, 'create_task', {
        'title': 'Probe empty',
        'ai_autonomy': 'autonomous',
      });
      final emptyTaskId = (emptyTask['task'] as Map)['task_id'] as String;
      final emptyEff = await _toolData(app, token, 'get_agent_efficiency', {
        'space': 'all',
        'task_id': emptyTaskId,
      });
      expect(emptyEff['groups'], isEmpty);
      expect((emptyEff['recommendation'] as Map)['recommended'], isNull);
      expect((emptyEff['recommendation'] as Map)['reason'], 'insufficient_samples');

      // Seed global samples (3 samples for global-agent/m1 → efficiency = 90/60 = 1.5).
      for (var i = 0; i < 3; i++) {
        await seedRun(
          'run-g-$i',
          todoSyncId: 'td-g-$i',
          agentName: 'global-agent',
          modelId: 'm-global',
          spaceId: 'personal',
          tags: ['docs'],
          effortMinutes: 30,
          actualMinutes: 20,
        );
      }
      // Seed space-level samples in 'backend' (3 samples for space-agent/m-space → eff = 2.0).
      for (var i = 0; i < 3; i++) {
        await seedRun(
          'run-s-$i',
          todoSyncId: 'td-s-$i',
          agentName: 'space-agent',
          modelId: 'm-space',
          spaceId: 'backend',
          tags: ['infra'],
          effortMinutes: 40,
          actualMinutes: 20,
        );
      }
      // Seed space+tag samples in 'backend' with tag 'api' (3 samples → eff = 3.0).
      for (var i = 0; i < 3; i++) {
        await seedRun(
          'run-st-$i',
          todoSyncId: 'td-st-$i',
          agentName: 'tag-agent',
          modelId: 'm-tag',
          spaceId: 'backend',
          tags: ['api', 'Agent'],
          effortMinutes: 60,
          actualMinutes: 20,
        );
      }
      // Running sample and null-effort completed sample.
      await seedRun(
        'run-running',
        todoSyncId: 'td-run',
        agentName: 'tag-agent',
        modelId: 'm-tag',
        spaceId: 'backend',
        status: 'running',
        actualMinutes: null,
      );
      await seedRun(
        'run-no-effort',
        todoSyncId: 'td-ne',
        agentName: 'tag-agent',
        modelId: 'm-tag',
        spaceId: 'backend',
        effortMinutes: null,
        actualMinutes: 10,
      );

      // Tier 1: space_and_tag match.
      final apiTask = await _toolDataInSpace(app, token, 'backend', 'create_task', {
        'title': 'Add API endpoint',
        'tags': ['api'],
        'ai_autonomy': 'autonomous',
      });
      final apiTaskId = (apiTask['task'] as Map)['task_id'] as String;
      final recTag = await _toolDataInSpace(app, token, 'backend', 'get_agent_efficiency', {
        'space': 'all',
        'task_id': apiTaskId,
      });
      final r1 = recTag['recommendation'] as Map<String, dynamic>;
      expect(r1['match_level'], 'space_and_tag');
      expect(r1['agent_name'], 'tag-agent');
      expect(r1['model_id'], 'm-tag');
      expect(r1['efficiency'], closeTo(3.0, 1e-9));

      final tagGroup = (recTag['groups'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((g) => g['agent_name'] == 'tag-agent');
      expect(tagGroup['completed'], 4);
      expect(tagGroup['efficiency_samples'], 3);
      expect(tagGroup['confidence'], 'medium');

      // claim_next_task surfaces recommended_model without altering priority order.
      final claimPreview = await _toolDataInSpace(app, token, 'backend', 'claim_next_task', {
        'dry_run': true,
      });
      expect(claimPreview['recommended_model'], 'm-tag');
      expect((claimPreview['task'] as Map)['task_id'], apiTaskId);

      // Tier 2: space fallback (different tag, still in 'backend').
      final otherTagTask = await _toolDataInSpace(app, token, 'backend', 'create_task', {
        'title': 'Refactor worker',
        'tags': ['unrelated'],
        'ai_autonomy': 'autonomous',
      });
      final otherTagTaskId = (otherTagTask['task'] as Map)['task_id'] as String;
      final recSpace = await _toolDataInSpace(app, token, 'backend', 'get_agent_efficiency', {
        'space': 'all',
        'task_id': otherTagTaskId,
      });
      final r2 = recSpace['recommendation'] as Map<String, dynamic>;
      expect(r2['match_level'], 'space');
      expect(r2['agent_name'], 'tag-agent');

      // Tier 3: global fallback (empty project space with no local runs).
      await _seed(
        app,
        userId,
        'space-fresh',
        type: RecordType.space,
        fields: {
          'slug': 'fresh',
          'name': 'Fresh',
          'description': null,
          'kind': 'project',
          'color': '#5F7183',
          'deletedAt': null,
        },
      );
      final freshTask = await _toolDataInSpace(app, token, 'fresh', 'create_task', {
        'title': 'First fresh task',
        'ai_autonomy': 'autonomous',
      });
      final freshTaskId = (freshTask['task'] as Map)['task_id'] as String;
      final recGlobal = await _toolDataInSpace(app, token, 'fresh', 'get_agent_efficiency', {
        'space': 'all',
        'task_id': freshTaskId,
      });
      final r3 = recGlobal['recommendation'] as Map<String, dynamic>;
      expect(r3['match_level'], 'global');
      expect(r3['agent_name'], 'tag-agent');

      // Verify min_samples filter removes groups below threshold from recommendation.
      final recNone = await _toolDataInSpace(app, token, 'fresh', 'get_agent_efficiency', {
        'space': 'all',
        'task_id': freshTaskId,
        'min_samples': 5,
      });
      expect((recNone['recommendation'] as Map)['recommended'], isNull);
      expect((recNone['recommendation'] as Map)['reason'], 'insufficient_samples');
    });
  });
}
