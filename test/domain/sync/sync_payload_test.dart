import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

void main() {
  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
  });

  tearDown(() => db.close());

  test('sync timestamps serialize as canonical UTC ISO-8601', () {
    final local = DateTime(2026, 10, 4, 9, 30);

    final serialized = isoOf(local);

    expect(serialized, local.toUtc().toIso8601String());
    expect(serialized, endsWith('Z'));
  });

  Todo todoWithEffort(int? effort) {
    final now = DateTime(2026, 12, 21);
    return Todo(
      id: 1,
      calendarId: calendarId,
      summary: 'Estimated',
      status: 'NEEDS-ACTION',
      priority: 0,
      effortMinutes: effort,
      recurrenceRevision: 0,
      percentComplete: 0,
      sortOrder: 0,
      serverRev: 0,
      createdAt: now,
      updatedAt: now,
    );
  }

  test('todo payload carries a positive effort estimate', () async {
    final payload = await todoToPayload(db, todoWithEffort(45));
    expect(payload['effortMinutes'], 45);
  });

  test('todo payload normalises non-positive estimates to null', () async {
    expect(
      (await todoToPayload(db, todoWithEffort(0)))['effortMinutes'],
      isNull,
    );
    expect(
      (await todoToPayload(db, todoWithEffort(-5)))['effortMinutes'],
      isNull,
    );
    expect(
      (await todoToPayload(db, todoWithEffort(null)))['effortMinutes'],
      isNull,
    );
  });

  test('a change to effortMinutes marks only effortMinutes dirty', () async {
    final before = await todoToPayload(db, todoWithEffort(45));
    final after = await todoToPayload(db, todoWithEffort(90));
    final dirty = dirtyFields(after, before);
    expect(dirty.keys, ['effortMinutes']);
    expect(dirty['effortMinutes'], 90);
  });

  test('event payload carries the pinned series wall-clock timezone', () async {
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
    final now = DateTime.utc(2026, 12, 21);
    final event = Event(
      id: 1,
      calendarId: calendarId,
      summary: 'Zoned series',
      startDt: DateTime.utc(2026, 3, 6, 14),
      endDt: DateTime.utc(2026, 3, 6, 14, 30),
      isAllDay: false,
      rrule: 'FREQ=DAILY;COUNT=4',
      exdates: '2026-03-07T09:00:00',
      createdAt: now,
      updatedAt: now,
      serverRev: 0,
    );
    final payload = await eventToPayload(db, event);
    final timezone = payload['timezone'] as String;
    expect(() => IanaTimeZone.validateSyntax(timezone), returnsNormally);
    expect(timezone, 'Asia/Shanghai');
    expect(payload['startDt'], '2026-03-06T14:00:00.000Z');
    expect(payload['exdates'], '2026-03-07T09:00:00');
  });

  test(
    'localTimeZoneName preserves pinned zone after recurrence tz init',
    () {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('America/Los_Angeles'));
      ensureTodoRecurrenceTimeZonesInitialized();
      expect(localTimeZoneName(), 'America/Los_Angeles');
    },
  );

  test('isValidIanaTimeZone accepts only known IANA names', () {
    tzdata.initializeTimeZones();
    expect(isValidIanaTimeZone('Asia/Shanghai'), isTrue);
    expect(isValidIanaTimeZone('America/New_York'), isTrue);
    expect(isValidIanaTimeZone('UTC'), isTrue);
    expect(isValidIanaTimeZone(null), isFalse);
    expect(isValidIanaTimeZone(''), isFalse);
    expect(isValidIanaTimeZone('   '), isFalse);
    expect(isValidIanaTimeZone('Mars/Olympus_Mons'), isFalse);
    expect(isValidIanaTimeZone('not a zone'), isFalse);
    expect(isValidIanaTimeZone(42), isFalse);
  });

  test('a recurrence change always carries its whole revisioned group', () {
    final dirty = dirtyFields(
      {
        'summary': 'Series',
        'recurrenceSpec': {'timeZone': 'Asia/Tokyo'},
        'recurrenceRevision': 2,
        'recurrenceLegacyState': 'knownZoned',
      },
      {
        'summary': 'Series',
        'recurrenceSpec': {'timeZone': 'Asia/Shanghai'},
        'recurrenceRevision': 1,
        'recurrenceLegacyState': 'knownZoned',
      },
    );
    expect(
      dirty.keys,
      containsAll([
        'recurrenceSpec',
        'recurrenceRevision',
        'recurrenceLegacyState',
      ]),
    );
    expect(dirty.keys, isNot(contains('summary')));
  });
}
