import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/system_calendar_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/task_allocation_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/backup_service.dart';
import 'package:dayspark/domain/services/ics_service.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';
import 'package:dayspark/domain/services/system_calendar_sync.dart';
import 'package:dayspark/domain/services/tabular_import/tabular_import_service.dart';

import '../../helpers/fake_system_calendar_service.dart';
import '../../helpers/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeSystemCalendarService service;
  late int calendarId;
  late DateTime now;
  late SystemCalendarSyncConfig config;
  late SystemCalendarSyncEngine engine;
  late List<SystemCalendarSyncStatus> statuses;

  Future<int> createEvent({
    String summary = 'Meeting',
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String? description,
    String? location,
    String? rrule,
  }) => RecordScope.run(
    db,
    (tx) => EventWriter.create(
      db,
      tx,
      EventsCompanion.insert(
        calendarId: calendarId,
        summary: summary,
        startDt: start,
        endDt: end,
        isAllDay: Value(allDay),
        description: Value(description),
        location: Value(location),
        rrule: Value(rrule),
      ),
    ),
  );

  Future<int> createTodo(String summary) => RecordScope.run(
    db,
    (tx) => TodoWriter.create(
      db,
      tx,
      TodosCompanion.insert(calendarId: calendarId, summary: summary),
    ),
  );

  Future<int> createAllocation(int todoId, DateTime start, DateTime end) =>
      RecordScope.run(
        db,
        (tx) => TaskAllocationWriter.create(
          db,
          tx,
          todoId: todoId,
          startAt: start,
          endAt: end,
        ),
      );

  Future<Event?> readEvent(int id) =>
      (db.select(db.events)..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<TaskAllocation?> readAllocation(int id) => (db.select(
    db.taskAllocations,
  )..where((row) => row.id.equals(id))).getSingleOrNull();

  Future<List<SystemCalendarLink>> links() =>
      db.select(db.systemCalendarLinks).get();

  Future<void> editLocalEvent(
    int id, {
    String? summary,
    DateTime? start,
    DateTime? end,
    String? description,
    String? location,
  }) => RecordScope.run(
    db,
    (tx) => EventWriter.update(
      db,
      tx,
      id,
      EventsCompanion(
        summary: summary == null ? const Value.absent() : Value(summary),
        startDt: start == null ? const Value.absent() : Value(start),
        endDt: end == null ? const Value.absent() : Value(end),
        description: description == null
            ? const Value.absent()
            : Value(description),
        location: location == null ? const Value.absent() : Value(location),
      ),
    ),
  );

  Future<void> editLocalAllocation(int id, DateTime start, DateTime end) =>
      RecordScope.run(
        db,
        (tx) => TaskAllocationWriter.reschedule(
          db,
          tx,
          id: id,
          startAt: start,
          endAt: end,
        ),
      );

  SystemCalendarSyncConfig makeConfig(
    SystemCalendarSyncMode mode, {
    String? calendarId,
    bool enabled = true,
  }) => SystemCalendarSyncConfig(
    enabled: enabled,
    mode: mode,
    calendarId: calendarId,
    todoPrefix: '待办：',
    todoSourceLine: '来自 DaySpark 待办安排',
  );

  setUp(() async {
    db = createTestDatabase();
    service = FakeSystemCalendarService();
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    now = DateTime(2026, 6, 15, 9, 0);
    config = makeConfig(SystemCalendarSyncMode.sourceOfTruth);
    statuses = [];
    engine = SystemCalendarSyncEngine(
      db: db,
      service: service,
      readConfig: () => config,
      onCalendarIdChanged: (id) async {
        config = makeConfig(
          config.mode,
          calendarId: id,
          enabled: config.enabled,
        );
      },
      onStatusChanged: statuses.add,
      clock: () => now,
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('first sync writes upcoming events and allocations once', () async {
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
      description: 'Agenda',
      location: 'Room 1',
    );
    final allDayId = await createEvent(
      summary: 'Holiday',
      start: DateTime(2026, 6, 16),
      end: DateTime(2026, 6, 17),
      allDay: true,
    );
    final pastId = await createEvent(
      summary: 'Past',
      start: now.subtract(const Duration(days: 2)),
      end: now.subtract(const Duration(days: 1)),
    );
    final todoId = await createTodo('Write report');
    final allocationId = await createAllocation(
      todoId,
      now.add(const Duration(hours: 3)),
      now.add(const Duration(hours: 4)),
    );
    final cancelledTodo = await createTodo('Cancelled');
    final cancelledId = await createAllocation(
      cancelledTodo,
      now.add(const Duration(hours: 5)),
      now.add(const Duration(hours: 6)),
    );
    await RecordScope.run(
      db,
      (tx) => TaskAllocationWriter.cancel(db, tx, cancelledId),
    );

    await engine.syncNow();

    expect(engine.status.error, isNull);
    expect(engine.status.needsWritePermission, isFalse);
    expect(engine.status.failures, isEmpty);
    expect(config.calendarId, isNotNull);
    final dedicated = service.calendars.single;
    expect(dedicated.name, 'DaySpark');
    expect(dedicated.isLocal, isTrue);

    final synced = service.eventsInCalendar(dedicated.id);
    expect(synced, hasLength(3));
    final meeting = synced.firstWhere((e) => e.title == 'Meeting');
    expect(meeting.notes, 'Agenda');
    expect(meeting.location, 'Room 1');
    final holiday = synced.firstWhere((e) => e.title == 'Holiday');
    expect(holiday.allDay, isTrue);
    final todoEvent = synced.firstWhere((e) => e.title == '待办：Write report');
    expect(todoEvent.notes, '来自 DaySpark 待办安排');
    expect(todoEvent.start, now.add(const Duration(hours: 3)));

    final allLinks = await links();
    expect(allLinks, hasLength(3));
    expect(
      allLinks.map((l) => '${l.entityType}:${l.entityId}').toSet(),
      {'event:$eventId', 'event:$allDayId', 'allocation:$allocationId'},
    );
    expect(
      allLinks.any((l) => l.entityType == 'event' && l.entityId == pastId),
      isFalse,
    );
    expect(
      allLinks.any(
        (l) => l.entityType == 'allocation' && l.entityId == cancelledId,
      ),
      isFalse,
    );

    final createCalls = service.createCalls;
    final updateCalls = service.updateCalls;
    await engine.syncNow();
    expect(service.createCalls, createCalls);
    expect(service.updateCalls, updateCalls);
    expect(await links(), hasLength(3));
    expect(service.eventsInCalendar(dedicated.id), hasLength(3));

    // Mappings never enter the cloud outbox.
    final outbox = await db.select(db.syncOutbox).get();
    expect(outbox.every((row) => !row.type.contains('system')), isTrue);
    expect(outbox.every((row) => !row.payloadJson!.contains('snapshot')), isTrue);
  });

  test('recurring events expand to at most 60 single instances', () async {
    final start = DateTime(2026, 6, 15, 10, 0);
    await createEvent(
      summary: 'Standup',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      rrule: 'FREQ=DAILY',
    );

    await engine.syncNow();

    final allLinks = await links();
    expect(allLinks, hasLength(SystemCalendarSyncEngine.maxRecurringOccurrences));
    expect(allLinks.every((l) => l.occurrenceStartMs != 0), isTrue);
    final synced = service.eventsInCalendar(config.calendarId!);
    expect(synced, hasLength(60));
    expect(synced.every((e) => e.title == 'Standup'), isTrue);
    final starts = synced.map((e) => e.start).toList()..sort();
    expect(starts.first, start);
    expect(
      starts.last.difference(start).inDays,
      SystemCalendarSyncEngine.maxRecurringOccurrences - 1,
    );
  });

  test('EXDATE removes the matching system instance', () async {
    final start = DateTime(2026, 6, 15, 10, 0);
    final eventId = await createEvent(
      summary: 'Standup',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      rrule: 'FREQ=DAILY;COUNT=4',
    );
    await engine.syncNow();
    expect(service.eventsInCalendar(config.calendarId!), hasLength(4));

    final secondStart = DateTime(2026, 6, 16, 10, 0);
    await RecordScope.run(
      db,
      (tx) => EventWriter.excludeOccurrence(db, tx, eventId, secondStart),
    );
    await engine.syncNow();

    final synced = service.eventsInCalendar(config.calendarId!);
    expect(synced, hasLength(3));
    expect(
      synced.any(
        (e) =>
            e.start.year == secondStart.year &&
            e.start.month == secondStart.month &&
            e.start.day == secondStart.day,
      ),
      isFalse,
    );
    expect(await links(), hasLength(3));
  });

  test('source of truth applies system edits and deletes to events', () async {
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    final todoId = await createTodo('Write report');
    final allocationId = await createAllocation(
      todoId,
      now.add(const Duration(hours: 3)),
      now.add(const Duration(hours: 4)),
    );
    await engine.syncNow();

    final eventLink = (await links()).firstWhere(
      (l) => l.entityType == 'event' && l.entityId == eventId,
    );
    final allocationLink = (await links()).firstWhere(
      (l) => l.entityType == 'allocation' && l.entityId == allocationId,
    );

    service.updateEventExternally(
      eventLink.systemEventId,
      title: 'Renamed in system',
      start: now.add(const Duration(hours: 2)),
      end: now.add(const Duration(hours: 3)),
    );
    service.removeEventExternally(allocationLink.systemEventId);

    await engine.syncNow();

    final event = (await readEvent(eventId))!;
    expect(event.summary, 'Renamed in system');
    expect(event.startDt, now.add(const Duration(hours: 2)));
    expect(event.endDt, now.add(const Duration(hours: 3)));
    final allocation = (await readAllocation(allocationId))!;
    expect(allocation.state, 'cancelledByUser');
    expect(await links(), hasLength(1));

    // System delete of a plain event moves it to the DaySpark trash.
    service.removeEventExternally(eventLink.systemEventId);
    await engine.syncNow();
    expect((await readEvent(eventId))!.deletedAt, isNotNull);
    expect(await links(), isEmpty);
  });

  test('source of truth applies system edits to allocation times', () async {
    final todoId = await createTodo('Write report');
    final allocationId = await createAllocation(
      todoId,
      now.add(const Duration(hours: 3)),
      now.add(const Duration(hours: 4)),
    );
    await engine.syncNow();
    final allocationLink = (await links()).single;
    final newStart = now.add(const Duration(hours: 5));
    final newEnd = now.add(const Duration(hours: 6));
    service.updateEventExternally(
      allocationLink.systemEventId,
      start: newStart,
      end: newEnd,
    );

    await engine.syncNow();

    final allocation = (await readAllocation(allocationId))!;
    expect(allocation.state, 'active');
    expect(allocation.startAt.toLocal(), newStart);
    expect(allocation.endAt.toLocal(), newEnd);

    // Local edits push back to the system event.
    final localStart = now.add(const Duration(hours: 7));
    final localEnd = now.add(const Duration(hours: 8));
    await editLocalAllocation(allocationId, localStart, localEnd);
    await engine.syncNow();
    final sys = service.events[allocationLink.systemEventId]!;
    expect(sys.start, localStart);
    expect(sys.end, localEnd);
  });

  test('write only ignores system edits and recreates deleted events', () async {
    config = makeConfig(SystemCalendarSyncMode.writeOnly);
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    await engine.syncNow();
    final link = (await links()).single;

    service.updateEventExternally(link.systemEventId, title: 'System title');
    await engine.syncNow();
    expect((await readEvent(eventId))!.summary, 'Meeting');
    expect(engine.status.conflicts, isEmpty);

    // A local edit overwrites the system edit.
    await editLocalEvent(eventId, summary: 'Local title');
    await engine.syncNow();
    expect(service.events[link.systemEventId]!.title, 'Local title');
    expect((await readEvent(eventId))!.summary, 'Local title');

    // A system delete is ignored until the next local edit recreates it.
    service.removeEventExternally(link.systemEventId);
    await engine.syncNow();
    expect((await readEvent(eventId))!.deletedAt, isNull);
    expect(service.eventsInCalendar(config.calendarId!), isEmpty);

    await editLocalEvent(eventId, description: 'Edited locally');
    await engine.syncNow();
    final recreated = service.eventsInCalendar(config.calendarId!);
    expect(recreated, hasLength(1));
    expect(recreated.single.notes, 'Edited locally');
    final updatedLink = (await links()).single;
    expect(updatedLink.systemEventId, recreated.single.eventId);
    expect(updatedLink.systemEventId, isNot(link.systemEventId));
  });

  test('ask on conflict records conflicts and resolves each side', () async {
    config = makeConfig(SystemCalendarSyncMode.askOnConflict);
    final keepLocalId = await createEvent(
      summary: 'Keep local',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    final keepSystemId = await createEvent(
      summary: 'Keep system',
      start: now.add(const Duration(hours: 3)),
      end: now.add(const Duration(hours: 4)),
    );
    await engine.syncNow();
    final allLinks = await links();
    final localLink = allLinks.firstWhere((l) => l.entityId == keepLocalId);
    final systemLink = allLinks.firstWhere((l) => l.entityId == keepSystemId);

    service.updateEventExternally(localLink.systemEventId, title: 'Sys A');
    await editLocalEvent(keepLocalId, summary: 'Local A');
    service.updateEventExternally(systemLink.systemEventId, title: 'Sys B');
    await editLocalEvent(keepSystemId, summary: 'Local B');

    await engine.syncNow();
    expect(engine.status.conflicts, hasLength(2));
    // Nothing was overwritten before the user decides.
    expect((await readEvent(keepLocalId))!.summary, 'Local A');
    expect((await readEvent(keepSystemId))!.summary, 'Local B');
    expect(service.events[localLink.systemEventId]!.title, 'Sys A');
    expect(service.events[systemLink.systemEventId]!.title, 'Sys B');

    final conflictLocal = engine.status.conflicts.firstWhere(
      (c) => c.entityId == keepLocalId,
    );
    final conflictSystem = engine.status.conflicts.firstWhere(
      (c) => c.entityId == keepSystemId,
    );
    await engine.resolveConflict(conflictLocal.id, keepLocal: true);
    await engine.resolveConflict(conflictSystem.id, keepLocal: false);

    expect(engine.status.conflicts, isEmpty);
    expect((await readEvent(keepLocalId))!.summary, 'Local A');
    expect(service.events[localLink.systemEventId]!.title, 'Local A');
    expect((await readEvent(keepSystemId))!.summary, 'Sys B');
    expect(service.events[systemLink.systemEventId]!.title, 'Sys B');

    // A stable snapshot after resolution produces no new conflicts.
    await engine.syncNow();
    expect(engine.status.conflicts, isEmpty);
  });

  test('ask on conflict merges one-sided changes without asking', () async {
    config = makeConfig(SystemCalendarSyncMode.askOnConflict);
    final systemEditedId = await createEvent(
      summary: 'Original',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    final localEditedId = await createEvent(
      summary: 'Local side',
      start: now.add(const Duration(hours: 3)),
      end: now.add(const Duration(hours: 4)),
    );
    await engine.syncNow();
    final allLinks = await links();
    final systemLink = allLinks.firstWhere(
      (l) => l.entityId == systemEditedId,
    );
    final localLink = allLinks.firstWhere((l) => l.entityId == localEditedId);

    service.updateEventExternally(systemLink.systemEventId, title: 'From sys');
    await editLocalEvent(localEditedId, summary: 'From local');

    await engine.syncNow();

    expect(engine.status.conflicts, isEmpty);
    expect((await readEvent(systemEditedId))!.summary, 'From sys');
    expect(service.events[localLink.systemEventId]!.title, 'From local');
  });

  test('recurring system delete excludes the occurrence', () async {
    final start = DateTime(2026, 6, 15, 10, 0);
    final eventId = await createEvent(
      summary: 'Standup',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      rrule: 'FREQ=DAILY;COUNT=4',
    );
    await engine.syncNow();
    final secondStart = DateTime(2026, 6, 16, 10, 0);
    final secondLink = (await links()).firstWhere(
      (l) => l.occurrenceStartMs == secondStart.millisecondsSinceEpoch,
    );
    service.removeEventExternally(secondLink.systemEventId);

    await engine.syncNow();

    final event = (await readEvent(eventId))!;
    expect(event.deletedAt, isNull);
    expect(event.exdates, isNotNull);
    expect(event.exdates, contains('2026-06-16'));
    expect(service.eventsInCalendar(config.calendarId!), hasLength(3));
    expect(await links(), hasLength(3));
  });

  test('recurring system edit splits out a single event', () async {
    final start = DateTime(2026, 6, 15, 10, 0);
    final eventId = await createEvent(
      summary: 'Standup',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      rrule: 'FREQ=DAILY;COUNT=4',
    );
    await engine.syncNow();
    final secondStart = DateTime(2026, 6, 16, 10, 0);
    final secondLink = (await links()).firstWhere(
      (l) => l.occurrenceStartMs == secondStart.millisecondsSinceEpoch,
    );
    final movedStart = DateTime(2026, 6, 16, 14, 0);
    final movedEnd = DateTime(2026, 6, 16, 15, 0);
    service.updateEventExternally(
      secondLink.systemEventId,
      title: 'Moved standup',
      start: movedStart,
      end: movedEnd,
    );

    await engine.syncNow();

    final series = (await readEvent(eventId))!;
    expect(series.rrule, 'FREQ=DAILY;COUNT=4');
    expect(series.exdates, contains('2026-06-16'));
    final allEvents = await db.select(db.events).get();
    final moved = allEvents.where((e) => e.summary == 'Moved standup').single;
    expect(moved.startDt, movedStart);
    expect(moved.endDt, movedEnd);
    expect(moved.rrule, isNull);
    final movedLink = (await links()).firstWhere(
      (l) => l.entityType == 'event' && l.entityId == moved.id,
    );
    expect(movedLink.occurrenceStartMs, 0);
    expect(movedLink.systemEventId, secondLink.systemEventId);
    // Three remaining occurrences of the series plus the moved single event.
    expect(service.eventsInCalendar(config.calendarId!), hasLength(4));
  });

  test('recreating a deleted dedicated calendar rebuilds mappings only', () async {
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    await engine.syncNow();
    final firstCalendarId = config.calendarId!;
    expect(service.eventsInCalendar(firstCalendarId), hasLength(1));

    service.removeCalendarExternally(firstCalendarId);
    await engine.syncNow();

    expect(config.calendarId, isNot(firstCalendarId));
    expect(service.eventsInCalendar(config.calendarId!), hasLength(1));
    final allLinks = await links();
    expect(allLinks, hasLength(1));
    expect(allLinks.single.systemCalendarId, config.calendarId);
    final event = (await readEvent(eventId))!;
    expect(event.deletedAt, isNull);
    expect(event.summary, 'Meeting');
  });

  test('cleanup deletes the dedicated calendar and keeps DaySpark data',
      () async {
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    await engine.syncNow();
    final dedicatedId = config.calendarId!;

    expect(await engine.cleanupDedicatedCalendar(), isTrue);

    expect(service.calendars.any((c) => c.id == dedicatedId), isFalse);
    expect(await links(), isEmpty);
    expect(config.calendarId, isNull);
    expect((await readEvent(eventId))!.deletedAt, isNull);

    // Re-enabling writes fresh copies, not duplicates.
    await engine.syncNow();
    expect(config.calendarId, isNotNull);
    expect(service.eventsInCalendar(config.calendarId!), hasLength(1));
    expect(await links(), hasLength(1));
  });

  test('missing write permission reports a permission state', () async {
    service.writeAccess = SystemCalendarAccess.denied;
    await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );

    await engine.syncNow();

    expect(engine.status.needsWritePermission, isTrue);
    expect(engine.status.error, 'permission');
    expect(await links(), isEmpty);
    expect(service.calendars, isEmpty);
    expect(service.createCalls, 0);

    service.writeAccess = SystemCalendarAccess.granted;
    await engine.syncNow();
    expect(engine.status.needsWritePermission, isFalse);
    expect(engine.status.error, isNull);
    expect(await links(), hasLength(1));
  });

  test('failed writes are reported and retried on the next sync', () async {
    service.failCreate = true;
    final eventId = await createEvent(
      summary: 'Meeting',
      start: now.add(const Duration(hours: 1)),
      end: now.add(const Duration(hours: 2)),
    );
    await createEvent(
      summary: 'Second',
      start: now.add(const Duration(hours: 3)),
      end: now.add(const Duration(hours: 4)),
    );

    await engine.syncNow();
    expect(engine.status.failures, hasLength(2));
    expect(
      engine.status.failures.map((f) => f.entityKey),
      contains('event:$eventId'),
    );
    expect(await links(), isEmpty);

    service.failCreate = false;
    await engine.syncNow();
    expect(engine.status.failures, isEmpty);
    expect(await links(), hasLength(2));
    expect(service.eventsInCalendar(config.calendarId!), hasLength(2));
  });

  group('batch protection, test isolation & import coalescing', () {
    test('AppDatabase.forTesting blocks the default platform calendar channel',
        () async {
      const channel = MethodChannel('com.dayspark.app/system_calendar');
      final methodCalls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            methodCalls.add(call.method);
            return 'granted';
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      expect(db.isTesting, isTrue);
      await createEvent(
        summary: 'Isolated',
        start: now.add(const Duration(hours: 1)),
        end: now.add(const Duration(hours: 2)),
      );
      final realChannelEngine = SystemCalendarSyncEngine(
        db: db,
        service: const SystemCalendarService(),
        readConfig: () => config,
        onCalendarIdChanged: (_) async {},
        onStatusChanged: (_) {},
        clock: () => now,
      );

      await realChannelEngine.syncNow();

      expect(methodCalls, isEmpty);
      expect(realChannelEngine.status.error, isNull);
      expect(await links(), isEmpty);
    });

    test('runtime disables automatic mirroring by default for test databases',
        () async {
      SharedPreferences.setMockInitialValues({
        'system_calendar_sync_enabled': true,
      });
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          systemCalendarServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(systemCalendarMirrorDisabledProvider), isTrue);
      container.read(systemCalendarSyncRuntimeProvider);
      await pumpEventQueue();
      await createEvent(
        summary: 'No mirror in test',
        start: now.add(const Duration(hours: 1)),
        end: now.add(const Duration(hours: 2)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(service.createCalls, 0);
      expect(await links(), isEmpty);
    });

    test('syncs >100 events and allocations in batches of 100 without truncation',
        () async {
      final createCountsAtYield = <int>[];
      final batchedEngine = SystemCalendarSyncEngine(
        db: db,
        service: service,
        readConfig: () => config,
        onCalendarIdChanged: (id) async {
          config = makeConfig(
            config.mode,
            calendarId: id,
            enabled: config.enabled,
          );
        },
        onStatusChanged: (_) {},
        clock: () => now,
        yieldFn: () async {
          createCountsAtYield.add(service.createCalls);
        },
      );

      for (var i = 0; i < 250; i++) {
        await createEvent(
          summary: 'Event $i',
          start: now.add(Duration(hours: 1 + i)),
          end: now.add(Duration(hours: 2 + i)),
        );
      }
      for (var i = 0; i < 10; i++) {
        final todoId = await createTodo('Todo $i');
        await createAllocation(
          todoId,
          now.add(Duration(hours: 1 + i)),
          now.add(Duration(hours: 2 + i)),
        );
      }

      await batchedEngine.syncNow();

      expect(createCountsAtYield, [100, 200]);
      expect(batchedEngine.status.interrupted, isFalse);
      expect(batchedEngine.status.error, isNull);
      expect(batchedEngine.status.failures, isEmpty);
      expect(batchedEngine.status.syncedCount, 260);
      expect(batchedEngine.status.pendingCount, 0);
      expect(service.createCalls, 260);
      expect(service.eventsInCalendar(config.calendarId!), hasLength(260));
      expect(await links(), hasLength(260));

      // Second sync chunks getEventsByIds to <= 100 and produces zero duplicates.
      service.getEventsByIdsBatchSizes.clear();
      await batchedEngine.syncNow();
      expect(service.getEventsByIdsBatchSizes, [100, 100, 60]);
      expect(service.createCalls, 260);
      expect(service.updateCalls, 0);
      expect(service.eventsInCalendar(config.calendarId!), hasLength(260));
      expect(await links(), hasLength(260));
    });

    test('interrupted batch sync resumes from persisted links with zero duplicates',
        () async {
      late SystemCalendarSyncEngine resumableEngine;
      var stopOnFirstYield = true;
      resumableEngine = SystemCalendarSyncEngine(
        db: db,
        service: service,
        readConfig: () => config,
        onCalendarIdChanged: (id) async {
          config = makeConfig(
            config.mode,
            calendarId: id,
            enabled: config.enabled,
          );
        },
        onStatusChanged: (_) {},
        clock: () => now,
        yieldFn: () async {
          if (stopOnFirstYield) {
            stopOnFirstYield = false;
            resumableEngine.requestStop();
          }
        },
      );

      for (var i = 0; i < 250; i++) {
        await createEvent(
          summary: 'Resume $i',
          start: now.add(Duration(hours: 1 + i)),
          end: now.add(Duration(hours: 2 + i)),
        );
      }

      await resumableEngine.syncNow();

      expect(resumableEngine.status.interrupted, isTrue);
      expect(resumableEngine.status.error, isNull);
      expect(resumableEngine.status.lastSyncedAt, isNull);
      expect(resumableEngine.status.syncedCount, 100);
      expect(resumableEngine.status.pendingCount, 150);
      expect(service.createCalls, 100);
      expect(await links(), hasLength(100));
      expect(service.eventsInCalendar(config.calendarId!), hasLength(100));

      // Resume: only the remaining 150 events are written.
      await resumableEngine.syncNow();

      expect(resumableEngine.status.interrupted, isFalse);
      expect(resumableEngine.status.error, isNull);
      expect(resumableEngine.status.lastSyncedAt, isNotNull);
      expect(resumableEngine.status.syncedCount, 150);
      expect(resumableEngine.status.pendingCount, 0);
      expect(service.createCalls, 250);
      expect(await links(), hasLength(250));
      final synced = service.eventsInCalendar(config.calendarId!);
      expect(synced, hasLength(250));
      expect(synced.map((e) => e.title).toSet(), hasLength(250));
    });

    test('partial failures across batches retry cleanly without duplicates',
        () async {
      final externalCal = service.addCalendar(
        id: 'ext-work',
        name: 'Work',
        isLocal: false,
      );
      final externalEvent = service.addEvent(
        eventId: 'ext-evt-1',
        calendarId: externalCal.id,
        title: 'External Meeting',
        start: now.add(const Duration(hours: 2)),
        end: now.add(const Duration(hours: 3)),
        location: 'HQ',
        notes: 'Do not touch',
      );
      for (var i = 0; i < 120; i++) {
        await createEvent(
          summary: 'Item $i',
          start: now.add(Duration(hours: 1 + i)),
          end: now.add(Duration(hours: 2 + i)),
        );
      }
      service.failCreateTitles.addAll({'Item 15', 'Item 105'});

      await engine.syncNow();

      expect(engine.status.failures, hasLength(2));
      expect(await links(), hasLength(118));
      expect(service.eventsInCalendar(config.calendarId!), hasLength(118));
      expect(service.createCalls, 120);

      service.failCreateTitles.clear();
      await engine.syncNow();

      expect(engine.status.failures, isEmpty);
      expect(await links(), hasLength(120));
      expect(service.eventsInCalendar(config.calendarId!), hasLength(120));
      // Only the 2 previously failed items were retried.
      expect(service.createCalls, 122);

      // External non-DaySpark calendar and its events are untouched.
      expect(service.events[externalEvent.eventId]?.title, 'External Meeting');
      expect(service.events[externalEvent.eventId]?.location, 'HQ');
      expect(service.events[externalEvent.eventId]?.notes, 'Do not touch');
      expect(service.eventsInCalendar(externalCal.id), hasLength(1));
      expect(
        service.targetedWriteCalendarIds.contains(externalCal.id),
        isFalse,
      );
      expect(
        service.targetedDeleteEventIds.contains(externalEvent.eventId),
        isFalse,
      );
    });

    test('bulk import pauses auto-mirror and coalesces into one post-import sync',
        () async {
      SharedPreferences.setMockInitialValues({
        'system_calendar_sync_enabled': true,
      });
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          systemCalendarServiceProvider.overrideWithValue(service),
          systemCalendarMirrorDisabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(container.dispose);

      var syncRuns = 0;
      container.listen<SystemCalendarSyncStatus>(
        systemCalendarSyncStatusProvider,
        (prev, next) {
          if (next.running && prev?.running != true) {
            syncRuns++;
          }
        },
      );
      final gateEvents = <SystemCalendarGateEvent>[];
      final gateSub = SystemCalendarSyncGate.of(db).events.listen(
        gateEvents.add,
      );
      addTearDown(gateSub.cancel);

      container.read(systemCalendarSyncRuntimeProvider);
      await pumpEventQueue();
      // Wait for prefs load + initial sync.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      syncRuns = 0;
      gateEvents.clear();

      // 1) Tabular CSV import (5 todos -> 5 per-row RecordScope commits).
      final csv = utf8.encode(
        '标题,日期\n'
        'Row 1,2026-06-20\n'
        'Row 2,2026-06-21\n'
        'Row 3,2026-06-22\n'
        'Row 4,2026-06-23\n'
        'Row 5,2026-06-24\n',
      );
      await TabularImportService(db).importBytes(csv, calendarId: calendarId);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(gateEvents, [
        SystemCalendarGateEvent.paused,
        SystemCalendarGateEvent.resumedDirty,
      ]);
      expect(syncRuns, 1);

      // Duplicate re-import writes 0 rows -> triggers 0 syncs.
      syncRuns = 0;
      gateEvents.clear();
      await TabularImportService(db).importBytes(csv, calendarId: calendarId);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(gateEvents, [
        SystemCalendarGateEvent.paused,
        SystemCalendarGateEvent.resumedClean,
      ]);
      expect(syncRuns, 0);

      // 2) Backup restore with 120 future events coalesces into 1 full sync.
      final realNow = DateTime.now();
      syncRuns = 0;
      gateEvents.clear();
      final backupData = await BackupService(db).exportData();
      final eventList = (backupData['events'] as List<dynamic>);
      for (var i = 0; i < 120; i++) {
        eventList.add({
          'id': 1000 + i,
          'calendarId': calendarId,
          'summary': 'Restored $i',
          'description': null,
          'startDt': realNow.add(Duration(hours: 2 + i)).toUtc().toIso8601String(),
          'endDt': realNow.add(Duration(hours: 3 + i)).toUtc().toIso8601String(),
          'isAllDay': false,
          'location': null,
          'rrule': null,
          'exdates': null,
          'deletedAt': null,
          'syncId': 'restore-sync-$i',
          'icsUid': null,
        });
      }
      await BackupService(db).restoreData(backupData);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(gateEvents, [
        SystemCalendarGateEvent.paused,
        SystemCalendarGateEvent.resumedDirty,
      ]);
      expect(syncRuns, 1);
      final dedicatedId =
          container.read(systemCalendarSyncPrefsProvider).calendarId!;
      expect(service.eventsInCalendar(dedicatedId), hasLength(120));
      expect(await links(), hasLength(120));

      // 3) ICS import with 5 future events coalesces into 1 sync.
      syncRuns = 0;
      gateEvents.clear();
      final icsBuffer = StringBuffer()
        ..writeln('BEGIN:VCALENDAR')
        ..writeln('VERSION:2.0')
        ..writeln('PRODID:-//DaySpark//Test//EN');
      for (var i = 0; i < 5; i++) {
        final start = realNow.add(Duration(days: 20, hours: i));
        final end = start.add(const Duration(hours: 1));
        String fmt(DateTime d) =>
            '${d.year.toString().padLeft(4, '0')}'
            '${d.month.toString().padLeft(2, '0')}'
            '${d.day.toString().padLeft(2, '0')}T'
            '${d.hour.toString().padLeft(2, '0')}0000';
        icsBuffer
          ..writeln('BEGIN:VEVENT')
          ..writeln('UID:batch-ics-$i@dayspark')
          ..writeln('DTSTAMP:${fmt(realNow)}Z')
          ..writeln('SUMMARY:ICS $i')
          ..writeln('DTSTART:${fmt(start)}')
          ..writeln('DTEND:${fmt(end)}')
          ..writeln('END:VEVENT');
      }
      icsBuffer.writeln('END:VCALENDAR');
      final icsResult = await IcsService(db).importIcs(
        icsBuffer.toString(),
        calendarId,
      );
      expect(icsResult.events, 5);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(gateEvents, [
        SystemCalendarGateEvent.paused,
        SystemCalendarGateEvent.resumedDirty,
      ]);
      expect(syncRuns, 1);
      expect(service.eventsInCalendar(dedicatedId), hasLength(125));
      expect(await links(), hasLength(125));
    });

    test('rolled-back restore does not trigger a mirror sync', () async {
      final gate = SystemCalendarSyncGate.of(db);
      final gateEvents = <SystemCalendarGateEvent>[];
      final sub = gate.events.listen(gateEvents.add);
      addTearDown(sub.cancel);

      await expectLater(
        BackupService(db).restoreData({
          'events': [
            {'id': 1, 'calendarId': 'bad-type'},
          ],
        }),
        throwsA(anything),
      );
      await pumpEventQueue();
      expect(gate.isPaused, isFalse);
      expect(gateEvents, [
        SystemCalendarGateEvent.paused,
        SystemCalendarGateEvent.resumedClean,
      ]);
    });

    test('mid-sync import pause stops at batch boundary and marks gate dirty',
        () async {
      final gate = SystemCalendarSyncGate.of(db);
      final releaseImport = Completer<void>();
      Future<void>? activeImport;
      final pausableEngine = SystemCalendarSyncEngine(
        db: db,
        service: service,
        readConfig: () => config,
        onCalendarIdChanged: (id) async {
          config = makeConfig(
            config.mode,
            calendarId: id,
            enabled: config.enabled,
          );
        },
        onStatusChanged: (_) {},
        clock: () => now,
        yieldFn: () async {
          if (activeImport == null) {
            activeImport = gate.runPaused(
              () => releaseImport.future,
              requestSyncOnComplete: false,
            );
            // Allow runPaused to enter synchronously before returning.
            await Future<void>.microtask(() {});
          }
        },
      );
      for (var i = 0; i < 150; i++) {
        await createEvent(
          summary: 'Pause $i',
          start: now.add(Duration(hours: 1 + i)),
          end: now.add(Duration(hours: 2 + i)),
        );
      }

      await pausableEngine.syncNow();
      expect(pausableEngine.status.interrupted, isTrue);
      expect(pausableEngine.status.syncedCount, 100);
      expect(pausableEngine.status.pendingCount, 50);
      expect(gate.isPaused, isTrue);
      expect(gate.hasPendingSync, isTrue);
      expect(service.createCalls, 100);
      expect(await links(), hasLength(100));

      releaseImport.complete();
      await activeImport;
      expect(gate.isPaused, isFalse);

      // Resuming finishes the remaining 50 items with zero duplicates.
      await pausableEngine.syncNow();
      expect(pausableEngine.status.interrupted, isFalse);
      expect(pausableEngine.status.syncedCount, 50);
      expect(service.createCalls, 150);
      expect(await links(), hasLength(150));
    });
  });
}
