import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/reminder_reconciler.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/infrastructure/platform/notification_gateway.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import '../../support/fake_notification_os.dart';

/// The Windows backend reports only the ids of scheduled toasts: no payload,
/// title or body is read back from WinRT. These tests pin the reconciler
/// behaviour that depends on that contract.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  final now = DateTime(2026, 6, 1, 12);
  final due = DateTime(2026, 6, 10, 9);
  final trigger = DateTime(2026, 6, 10, 8);

  late AppDatabase db;
  late FakeNotificationOs os;
  late ReminderReconciler reconciler;
  late int calId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({appLocalePrefKey: 'en'});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    os = FakeNotificationOs(pendingPayloadsSupported: false);
    calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Test'));
    reconciler = ReminderReconciler(db: db, notifications: os, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> todoWithReminder() async {
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Todo',
            dueDate: Value(due),
          ),
        );
    return RecordScope.run(
      db,
      (tx) => ReminderWriter.add(
        db,
        tx,
        parentType: 'todo',
        parentId: todoId,
        triggerTime: trigger,
      ),
    );
  }

  test('id-only pending still converges on the desired slots', () async {
    final reminderId = await todoWithReminder();
    final slot = seriesSlotId(reminderId, 0);
    // A stale slot this app no longer desires must still be cancelled.
    os.seedRaw(id: 999999, rawPayload: '', fireAt: trigger);

    await reconciler.reconcileAll();

    expect(os.ids, contains(slot));
    expect(os.ids, isNot(contains(999999)));
    expect(os.entryFor(slot)?.fireAt, trigger);
  });

  test('id-only pending reschedules the same id without duplicating', () async {
    final reminderId = await todoWithReminder();
    final slot = seriesSlotId(reminderId, 0);
    await reconciler.reconcileAll();
    final firstFire = os.entryFor(slot)?.fireAt;

    // Content cannot be compared on this backend, so the reconciler rewrites
    // the slot; the platform replaces scheduled toasts by tag (same id).
    await reconciler.reconcileAll();

    expect(os.ids, {slot});
    expect(os.entryFor(slot)?.fireAt, firstFire);
  });

  test('a live snooze slot is preserved and a stray one is cancelled', () async {
    final reminderId = await todoWithReminder();
    await reconciler.reconcileAll();
    final snoozeId = snoozeSlotId(reminderId);
    final strayId = snoozeSlotId(reminderId + 50);
    await os.snooze(
      id: snoozeId,
      title: 'Snoozed',
      body: 'Snoozed',
      scheduledTime: now.add(const Duration(minutes: 30)),
      payload: NotificationPayload(
        parentType: 'todo',
        parentId: 1,
        reminderId: reminderId,
        kind: NotificationKind.snooze,
        fireAt: now.add(const Duration(minutes: 30)),
      ).encode(),
    );
    await os.snooze(
      id: strayId,
      title: 'Stray',
      body: 'Stray',
      scheduledTime: now.add(const Duration(minutes: 30)),
      payload: null,
    );

    await reconciler.reconcileAll();

    expect(os.ids, contains(snoozeId));
    expect(os.ids, isNot(contains(strayId)));
  });

  test('a snooze slot is cancelled when its parent todo is completed', () async {
    final reminderId = await todoWithReminder();
    await reconciler.reconcileAll();
    final snoozeId = snoozeSlotId(reminderId);
    await os.snooze(
      id: snoozeId,
      title: 'Snoozed',
      body: 'Snoozed',
      scheduledTime: now.add(const Duration(minutes: 30)),
      payload: null,
    );
    await db
        .update(db.todos)
        .write(const TodosCompanion(status: Value('COMPLETED')));

    await reconciler.reconcileAll();

    expect(os.ids, isNot(contains(snoozeId)));
  });

  test('a snooze slot is cancelled when its parent todo is soft-deleted', () async {
    final reminderId = await todoWithReminder();
    await reconciler.reconcileAll();
    final snoozeId = snoozeSlotId(reminderId);
    await os.snooze(
      id: snoozeId,
      title: 'Snoozed',
      body: 'Snoozed',
      scheduledTime: now.add(const Duration(minutes: 30)),
      payload: null,
    );
    await db
        .update(db.todos)
        .write(TodosCompanion(deletedAt: Value(now)));

    await reconciler.reconcileAll();

    expect(os.ids, isNot(contains(snoozeId)));
  });

  test('systemManaged permission schedules instead of blocking', () async {
    os.permission = R9NotificationPermission.systemManaged;
    final reminderId = await todoWithReminder();

    await reconciler.reconcileAll();

    expect(os.ids, contains(seriesSlotId(reminderId, 0)));
  });
}
