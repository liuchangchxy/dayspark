import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/sync/sync_applier.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

void main() {
  setUpAll(tzdata.initializeTimeZones);

  late AppDatabase db;
  late int calendarId;
  late tz.Location shanghai;
  late tz.Location losAngeles;

  setUp(() async {
    shanghai = tz.getLocation('Asia/Shanghai');
    losAngeles = tz.getLocation('America/Los_Angeles');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Personal',
            syncId: const Value('cal-tz-1'),
          ),
        );
  });

  tearDown(() => db.close());

  Todo buildTodo({
    required DateTime dueDate,
    required bool? dueHasTime,
    String syncId = 'todo-tz-1',
  }) {
    final now = DateTime.utc(2026, 1, 1);
    return Todo(
      id: 1,
      calendarId: calendarId,
      summary: 'Civil day todo',
      dueDate: dueDate,
      dueHasTime: dueHasTime,
      status: 'NEEDS-ACTION',
      priority: 0,
      recurrenceRevision: 0,
      percentComplete: 0,
      sortOrder: 0,
      syncId: syncId,
      serverRev: 0,
      createdAt: now,
      updatedAt: now,
    );
  }

  Event buildEvent({
    required DateTime startDt,
    required DateTime endDt,
    required bool isAllDay,
    String syncId = 'event-tz-1',
  }) {
    final now = DateTime.utc(2026, 1, 1);
    return Event(
      id: 1,
      calendarId: calendarId,
      summary: 'All-day event',
      startDt: startDt,
      endDt: endDt,
      isAllDay: isAllDay,
      createdAt: now,
      updatedAt: now,
      syncId: syncId,
      serverRev: 0,
    );
  }

  test('date-only todo preserves civil day between Shanghai and PST', () async {
    final shanghaiMidnight = tz.TZDateTime(shanghai, 2026, 1, 15);
    final payload = await todoToPayload(
      db,
      buildTodo(dueDate: shanghaiMidnight, dueHasTime: false),
    );

    // Must encode civil day 2026-01-15 in UTC midnight, not 2026-01-14T16:00:00Z.
    expect(payload['dueDate'], '2026-01-15T00:00:00.000Z');
    expect(payload['dueHasTime'], isFalse);

    final wireUtc = DateTime.parse(payload['dueDate']! as String).toUtc();
    expect((wireUtc.year, wireUtc.month, wireUtc.day), (2026, 1, 15));

    // Applying on a receiving device must land on local midnight 2026-01-15.
    final applier = SyncApplier(db);
    await RecordScope.run(db, (tx) async {
      await applier.apply(
        SyncRecord(
          type: RecordType.todo,
          id: 'todo-tz-1',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: payload,
        ),
        tx,
      );
    });
    final stored = (await db.select(db.todos).get()).single;
    expect(stored.dueDate, DateTime(2026, 1, 15));
    expect(stored.dueHasTime, isFalse);

    // Re-serializing from PST midnight must be idempotent (no dirty diff).
    final pstMidnight = tz.TZDateTime(losAngeles, 2026, 1, 15);
    final rePayload = await todoToPayload(
      db,
      buildTodo(dueDate: pstMidnight, dueHasTime: false),
    );
    expect(rePayload['dueDate'], '2026-01-15T00:00:00.000Z');
    expect(dirtyFields(rePayload, payload), isEmpty);
  });

  test('legacy date-only todo (dueHasTime=null, midnight) preserves civil day',
      () async {
    final shanghaiMidnight = tz.TZDateTime(shanghai, 2026, 1, 15);
    final payload = await todoToPayload(
      db,
      buildTodo(
        dueDate: shanghaiMidnight,
        dueHasTime: null,
        syncId: 'todo-tz-legacy',
      ),
    );
    expect(payload['dueDate'], '2026-01-15T00:00:00.000Z');

    final applier = SyncApplier(db);
    await RecordScope.run(db, (tx) async {
      await applier.apply(
        SyncRecord(
          type: RecordType.todo,
          id: 'todo-tz-legacy',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: payload,
        ),
        tx,
      );
    });
    final stored = (await db.select(db.todos).get()).single;
    expect(stored.dueDate, DateTime(2026, 1, 15));
  });

  test('timed todo keeps exact instant semantics (including explicit 00:00)',
      () async {
    final timedClock = tz.TZDateTime(shanghai, 2026, 1, 15, 9, 30);
    final timedPayload = await todoToPayload(
      db,
      buildTodo(
        dueDate: timedClock,
        dueHasTime: true,
        syncId: 'todo-tz-timed',
      ),
    );
    expect(timedPayload['dueDate'], '2026-01-15T01:30:00.000Z');

    final explicitMidnight = tz.TZDateTime(shanghai, 2026, 1, 15, 0, 0);
    final midnightPayload = await todoToPayload(
      db,
      buildTodo(
        dueDate: explicitMidnight,
        dueHasTime: true,
        syncId: 'todo-tz-midnight',
      ),
    );
    // Explicit timed midnight must preserve the instant (2026-01-14T16:00:00Z).
    expect(midnightPayload['dueDate'], '2026-01-14T16:00:00.000Z');

    final applier = SyncApplier(db);
    await RecordScope.run(db, (tx) async {
      await applier.apply(
        SyncRecord(
          type: RecordType.todo,
          id: 'todo-tz-timed',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: timedPayload,
        ),
        tx,
      );
      await applier.apply(
        SyncRecord(
          type: RecordType.todo,
          id: 'todo-tz-midnight',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: midnightPayload,
        ),
        tx,
      );
    });
    final rows = await db.select(db.todos).get();
    final timedRow = rows.firstWhere((r) => r.syncId == 'todo-tz-timed');
    final midnightRow = rows.firstWhere((r) => r.syncId == 'todo-tz-midnight');
    expect(
      timedRow.dueDate!.toUtc(),
      DateTime.utc(2026, 1, 15, 1, 30),
    );
    expect(
      midnightRow.dueDate!.toUtc(),
      DateTime.utc(2026, 1, 14, 16, 0),
    );
  });

  test('all-day event preserves civil days while timed event keeps instants',
      () async {
    final allDayPayload = await eventToPayload(
      db,
      buildEvent(
        startDt: tz.TZDateTime(shanghai, 2026, 1, 15),
        endDt: tz.TZDateTime(shanghai, 2026, 1, 16),
        isAllDay: true,
        syncId: 'event-allday',
      ),
    );
    expect(allDayPayload['startDt'], '2026-01-15T00:00:00.000Z');
    expect(allDayPayload['endDt'], '2026-01-16T00:00:00.000Z');

    final timedPayload = await eventToPayload(
      db,
      buildEvent(
        startDt: tz.TZDateTime(shanghai, 2026, 1, 15, 9),
        endDt: tz.TZDateTime(shanghai, 2026, 1, 15, 10),
        isAllDay: false,
        syncId: 'event-timed',
      ),
    );
    expect(timedPayload['startDt'], '2026-01-15T01:00:00.000Z');
    expect(timedPayload['endDt'], '2026-01-15T02:00:00.000Z');

    final applier = SyncApplier(db);
    await RecordScope.run(db, (tx) async {
      await applier.apply(
        SyncRecord(
          type: RecordType.event,
          id: 'event-allday',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: allDayPayload,
        ),
        tx,
      );
      await applier.apply(
        SyncRecord(
          type: RecordType.event,
          id: 'event-timed',
          rev: 1,
          deleted: false,
          serverTs: DateTime.utc(2026, 1, 15),
          payload: timedPayload,
        ),
        tx,
      );
    });
    final events = await db.select(db.events).get();
    final allDayRow = events.firstWhere((r) => r.syncId == 'event-allday');
    final timedRow = events.firstWhere((r) => r.syncId == 'event-timed');
    expect(allDayRow.startDt, DateTime(2026, 1, 15));
    expect(allDayRow.endDt, DateTime(2026, 1, 16));
    expect(timedRow.startDt.toUtc(), DateTime.utc(2026, 1, 15, 1));
    expect(timedRow.endDt.toUtc(), DateTime.utc(2026, 1, 15, 2));
  });

  test('backup zip round-trip keeps civil day for date-only todo and all-day event',
      () async {
    await db.into(db.todos).insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: 'Date only backup',
            dueDate: Value(DateTime(2026, 1, 15)),
            dueHasTime: const Value(false),
            syncId: const Value('todo-bkp-date'),
          ),
        );
    await db.into(db.events).insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'All day backup',
            startDt: DateTime(2026, 1, 15),
            endDt: DateTime(2026, 1, 16),
            isAllDay: const Value(true),
            syncId: const Value('event-bkp-allday'),
          ),
        );

    final bytes = await BackupService(db).exportZip();
    final archive = ZipDecoder().decodeBytes(bytes);
    final jsonText = utf8.decode(
      archive.files.firstWhere((f) => f.name == BackupService.dbEntryName).content as List<int>,
    );
    final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
    final exportedTodo = (decoded['todos'] as List).single as Map<String, dynamic>;
    final exportedEvent = (decoded['events'] as List).single as Map<String, dynamic>;
    expect(exportedTodo['dueDate'], '2026-01-15T00:00:00.000Z');
    expect(exportedEvent['startDt'], '2026-01-15T00:00:00.000Z');
    expect(exportedEvent['endDt'], '2026-01-16T00:00:00.000Z');

    final restoredDb = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(restoredDb.close);
    await BackupService(restoredDb).restoreZip(bytes);

    final todo = (await restoredDb.select(restoredDb.todos).get()).single;
    final event = (await restoredDb.select(restoredDb.events).get()).single;
    expect(todo.dueDate, DateTime(2026, 1, 15));
    expect(todo.dueHasTime, isFalse);
    expect(event.startDt, DateTime(2026, 1, 15));
    expect(event.endDt, DateTime(2026, 1, 16));
  });
}
