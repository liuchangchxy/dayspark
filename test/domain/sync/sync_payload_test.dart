import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/sync/sync_payload.dart';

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
