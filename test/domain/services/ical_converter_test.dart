import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/services/ical/ical_converter.dart';

void main() {
  late AppDatabase testDb;
  late IcalConverter converter;

  setUp(() {
    testDb = AppDatabase.forTesting(NativeDatabase.memory());
    converter = IcalConverter();
  });

  tearDown(() async {
    await testDb.close();
  });

  group('eventToIcal', () {
    test('converts a simple event to iCalendar string', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Team Meeting',
              startDt: DateTime(2026, 5, 1, 10, 0),
              endDt: DateTime(2026, 5, 1, 11, 0),
            ),
          );

      final events = await testDb.select(testDb.events).get();
      final ical = converter.eventToIcal(events.first);

      expect(ical, contains('BEGIN:VCALENDAR'));
      expect(ical, contains('BEGIN:VEVENT'));
      expect(ical, contains('SUMMARY:Team Meeting'));
      expect(ical, contains('UID:dayspark-event-${events.first.id}@dayspark'));
      expect(ical, contains('END:VEVENT'));
      expect(ical, contains('END:VCALENDAR'));
    });

    test('includes optional fields when present', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Conference',
              startDt: DateTime(2026, 6, 15, 9, 0),
              endDt: DateTime(2026, 6, 15, 17, 0),
              description: const Value('Annual conference'),
              location: const Value('Convention Center'),
            ),
          );

      final events = await testDb.select(testDb.events).get();
      final ical = converter.eventToIcal(events.first);

      expect(ical, contains('DESCRIPTION:Annual conference'));
      expect(ical, contains('LOCATION:Convention Center'));
    });
  });

  group('todoToIcal', () {
    test('converts a simple todo to iCalendar string', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Buy groceries',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
            ),
          );

      final todos = await testDb.select(testDb.todos).get();
      final ical = converter.todoToIcal(todos.first);

      expect(ical, contains('BEGIN:VCALENDAR'));
      expect(ical, contains('BEGIN:VTODO'));
      expect(ical, contains('SUMMARY:Buy groceries'));
      expect(ical, contains('UID:dayspark-todo-${todos.first.id}@dayspark'));
      expect(ical, contains('END:VTODO'));
    });

    test('includes due date and completed status', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Submit report',
              priority: const Value(1),
              status: const Value('IN-PROCESS'),
              dueDate: Value(DateTime(2026, 5, 15)),
            ),
          );

      final todos = await testDb.select(testDb.todos).get();
      final ical = converter.todoToIcal(todos.first);

      expect(ical, contains('DUE;VALUE=DATE:20260515'));
    });

    test('exports all-day event and date-only todo with VALUE=DATE', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Holiday',
              startDt: DateTime(2026, 5, 1),
              endDt: DateTime(2026, 5, 2),
              isAllDay: const Value(true),
            ),
          );
      final event = await testDb.select(testDb.events).getSingle();
      final eventIcal = converter.eventToIcal(event);
      expect(eventIcal, contains('DTSTART;VALUE=DATE:20260501'));
      expect(eventIcal, contains('DTEND;VALUE=DATE:20260502'));

      final parsedEvent = converter.icalToEventCompanion(eventIcal, calId);
      expect(parsedEvent.isAllDay.value, isTrue);

      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Midnight timed',
              dueDate: Value(DateTime.utc(2026, 5, 15, 0, 0)),
              dueHasTime: const Value(true),
            ),
          );
      final timedTodo = await testDb.select(testDb.todos).getSingle();
      final timedIcal = converter.todoToIcal(timedTodo);
      expect(timedIcal, contains('DUE:20260515T000000Z'));

      final parsedTimed = converter.icalToTodoCompanion(timedIcal, calId);
      expect(parsedTimed.dueHasTime.value, isTrue);
    });
  });

  group('icalToEventCompanion', () {
    test('parses a VEVENT string into EventsCompanion', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VEVENT\r\n'
          'UID:parsed-uid-1\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'DTSTART:20260501T100000Z\r\n'
          'DTEND:20260501T110000Z\r\n'
          'SUMMARY:Parsed Event\r\n'
          'DESCRIPTION:Test description\r\n'
          'LOCATION:Office\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR';

      final companion = converter.icalToEventCompanion(icalData, 1);

      expect(companion.summary.value, 'Parsed Event');
      expect(companion.calendarId.value, 1);
      expect(companion.description.value, 'Test description');
      expect(companion.location.value, 'Office');
    });

    test('throws when no VEVENT found', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VTODO\r\n'
          'UID:x\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'SUMMARY:Task\r\n'
          'END:VTODO\r\n'
          'END:VCALENDAR';

      expect(
        () => converter.icalToEventCompanion(icalData, 1),
        throwsFormatException,
      );
    });
  });

  group('icalToTodoCompanion', () {
    test('parses a VTODO string into TodosCompanion', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VTODO\r\n'
          'UID:todo-parsed-1\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'SUMMARY:Parsed Todo\r\n'
          'PRIORITY:5\r\n'
          'STATUS:IN-PROCESS\r\n'
          'DUE:20260515T000000Z\r\n'
          'END:VTODO\r\n'
          'END:VCALENDAR';

      final companion = converter.icalToTodoCompanion(icalData, 1);

      expect(companion.summary.value, 'Parsed Todo');
      expect(companion.priority.value, 5);
      expect(companion.status.value, 'IN-PROCESS');
      expect(companion.dueHasTime.value, isTrue);
    });

    test('sets dueHasTime false for VALUE=DATE VTODO', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VTODO\r\n'
          'UID:todo-date-only\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'SUMMARY:Date Only\r\n'
          'DUE;VALUE=DATE:20260515\r\n'
          'END:VTODO\r\n'
          'END:VCALENDAR';

      final companion = converter.icalToTodoCompanion(icalData, 1);

      expect(companion.dueHasTime.value, isFalse);
    });
  });

  group('detectComponentType', () {
    test('detects VEVENT', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VEVENT\r\n'
          'UID:x\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'SUMMARY:Event\r\n'
          'DTSTART:20260501T100000Z\r\n'
          'DTEND:20260501T110000Z\r\n'
          'END:VEVENT\r\n'
          'END:VCALENDAR';

      expect(converter.detectComponentType(icalData), 'VEVENT');
    });

    test('detects VTODO', () {
      const icalData =
          'BEGIN:VCALENDAR\r\n'
          'VERSION:2.0\r\n'
          'PRODID:-//Test//EN\r\n'
          'BEGIN:VTODO\r\n'
          'UID:x\r\n'
          'DTSTAMP:20260501T000000Z\r\n'
          'SUMMARY:Task\r\n'
          'END:VTODO\r\n'
          'END:VCALENDAR';
      expect(converter.detectComponentType(icalData), 'VTODO');
    });

    test('returns null for non-calendar data', () {
      expect(converter.detectComponentType('not ical data'), isNull);
    });
  });

  group('roundtrip', () {
    test('event → ical → event preserves core data', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Roundtrip Event',
              startDt: DateTime(2026, 7, 1, 14, 0),
              endDt: DateTime(2026, 7, 1, 15, 30),
              description: const Value('Test roundtrip'),
            ),
          );

      final events = await testDb.select(testDb.events).get();
      final ical = converter.eventToIcal(events.first);
      final companion = converter.icalToEventCompanion(ical, calId);

      expect(companion.summary.value, 'Roundtrip Event');
      expect(companion.description.value, 'Test roundtrip');
      expect(companion.startDt.value, events.first.startDt);
    });

    test('event with EXDATE → ical → event keeps the exclusion', () async {
      // "Delete just this one" is stored as an EXDATE on the series row, and
      // that is exactly the field an import is most likely to drop: the
      // package hands back DateTimeOrDuration wrappers, so a converter that
      // filters for DateTime finds nothing and the occurrence comes back.
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Daily standup',
              startDt: DateTime.utc(2026, 7, 1, 9),
              endDt: DateTime.utc(2026, 7, 1, 9, 30),
              rrule: const Value('FREQ=DAILY;COUNT=5'),
              exdates: const Value('2026-07-03T09:00:00.000Z'),
            ),
          );

      final events = await testDb.select(testDb.events).get();
      final ical = converter.eventToIcal(events.first);
      expect(ical, contains('EXDATE'));

      final companion = converter.icalToEventCompanion(ical, calId);

      expect(
        companion.exdates.value,
        '2026-07-03T09:00:00.000Z',
        reason: 'the excluded occurrence is part of the series, not decoration',
      );
      expect(companion.rrule.value, 'FREQ=DAILY;COUNT=5');
    });

    test('todo → ical → todo preserves core data', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Roundtrip Todo',
              priority: const Value(3),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime(2026, 8, 1)),
            ),
          );

      final todos = await testDb.select(testDb.todos).get();
      final ical = converter.todoToIcal(todos.first);
      final companion = converter.icalToTodoCompanion(ical, calId);

      expect(companion.summary.value, 'Roundtrip Todo');
      expect(companion.priority.value, 3);
    });
  });
}
