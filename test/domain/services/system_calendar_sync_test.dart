import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/task_allocation_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';
import 'package:dayspark/domain/services/system_calendar_sync.dart';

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
}
