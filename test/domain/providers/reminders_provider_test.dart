import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/providers/record_bus_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';

import '../../support/notification_gateway_adapter.dart';

class _MockNotificationService extends Mock implements NotificationService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase testDb;
  late ProviderContainer container;
  late _MockNotificationService notifMock;
  late TestNotificationGateway gateway;
  late int cancelCalls;
  late int scheduleCalls;

  void stubNotificationService() {
    when(() => notifMock.cancel(any())).thenAnswer((_) async {
      cancelCalls++;
    });
    when(
      () => notifMock.scheduleFromReminder(
        any(),
        eventReminderTitle: any(named: 'eventReminderTitle'),
        todoReminderTitle: any(named: 'todoReminderTitle'),
        eventReminderBody: any(named: 'eventReminderBody'),
        todoReminderBody: any(named: 'todoReminderBody'),
      ),
    ).thenAnswer((_) async {
      scheduleCalls++;
    });
  }

  Future<void> waitUntil(bool Function() condition) async {
    for (var i = 0; i < 200 && !condition(); i++) {
      await pumpEventQueue(times: 5);
    }
  }

  // 等到消费端真把这次变更交给 OS（条件等待），再多让几轮以捕捉"多余的一次"
  // ——通道① 与重排器并存时这里会数到 2。
  Future<void> waitForNotifCalls({int cancels = 0, int schedules = 0}) async {
    for (
      var i = 0;
      i < 200 && (cancelCalls < cancels || scheduleCalls < schedules);
      i++
    ) {
      await pumpEventQueue(times: 5);
    }
    await pumpEventQueue(times: 50);
  }

  // 先播一个"哨兵"待办 + 未来提醒，等到它被排就说明本会话的冷启动全量重算
  // 已落地；随后删掉哨兵行、清空 mock 历史，让 fixture 的事件批成为唯一被测批。
  Future<void> wireReconciler() async {
    final calId = await testDb
        .into(testDb.calendars)
        .insert(CalendarsCompanion.insert(name: 'Decoy'));
    final decoyId = await testDb
        .into(testDb.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Decoy',
            dueDate: Value(DateTime(2027, 1, 4, 9)),
          ),
        );
    await testDb
        .into(testDb.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: decoyId,
            triggerTime: DateTime(2027, 1, 4, 8),
          ),
        );
    container.read(reminderReconcilerProvider);
    await waitUntil(() => scheduleCalls > 0);
    await (testDb.delete(
      testDb.reminders,
    )..where((t) => t.parentId.equals(decoyId))).go();
    await (testDb.delete(
      testDb.todos,
    )..where((t) => t.id.equals(decoyId))).go();
    reset(notifMock);
    gateway.clearHeld();
    cancelCalls = 0;
    scheduleCalls = 0;
    stubNotificationService();
  }

  setUpAll(() {
    registerFallbackValue(
      Reminder(
        id: 0,
        parentType: 'todo',
        parentId: 0,
        triggerTime: DateTime(2020),
        isTriggered: false,
        serverRev: 0,
      ),
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({'app_locale': 'en'});
    notifMock = _MockNotificationService();
    gateway = TestNotificationGateway(notifMock);
    cancelCalls = 0;
    scheduleCalls = 0;
    stubNotificationService();
    testDb = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(testDb),
        notificationServiceProvider.overrideWithValue(gateway),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await testDb.close();
  });

  group('Reminders', () {
    test('insert and read reminder', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final eventId = await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Event',
              startDt: DateTime(2026, 5, 1),
              endDt: DateTime(2026, 5, 2),
            ),
          );

      final triggerTime = DateTime(2026, 4, 30, 23, 55);
      await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'event',
              parentId: eventId,
              triggerTime: triggerTime,
            ),
          );

      final reminders = await testDb.select(testDb.reminders).get();
      expect(reminders.length, 1);
      expect(reminders.first.parentType, 'event');
      expect(reminders.first.parentId, eventId);
      expect(reminders.first.isTriggered, false);
    });

    test('query reminders by parent', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final eventId = await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Event',
              startDt: DateTime(2026, 5, 1),
              endDt: DateTime(2026, 5, 2),
            ),
          );
      final todoId = await testDb
          .into(testDb.todos)
          .insert(TodosCompanion.insert(calendarId: calId, summary: 'Task'));

      await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'event',
              parentId: eventId,
              triggerTime: DateTime(2026, 4, 30, 23, 55),
            ),
          );
      await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'event',
              parentId: eventId,
              triggerTime: DateTime(2026, 4, 30, 23, 45),
            ),
          );
      await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: DateTime(2026, 4, 29),
            ),
          );

      final eventReminders =
          await (testDb.select(testDb.reminders)..where(
                (t) =>
                    t.parentType.equals('event') & t.parentId.equals(eventId),
              ))
              .get();
      expect(eventReminders.length, 2);

      final todoReminders =
          await (testDb.select(testDb.reminders)..where(
                (t) => t.parentType.equals('todo') & t.parentId.equals(todoId),
              ))
              .get();
      expect(todoReminders.length, 1);
    });

    test('delete reminder', () async {
      final id = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'event',
              parentId: 1,
              triggerTime: DateTime(2026, 5, 1),
            ),
          );

      await (testDb.delete(
        testDb.reminders,
      )..where((t) => t.id.equals(id))).go();
      final reminders = await testDb.select(testDb.reminders).get();
      expect(reminders.length, 0);
    });
  });

  group('loadNotificationStrings', () {
    test('returns zh strings for zh locale', () async {
      final strings = await loadNotificationStrings(locale: const Locale('zh'));
      expect(strings.eventReminderTitle, '日程提醒');
      expect(strings.todoReminderTitle, '待办提醒');
      expect(strings.eventReminderBody, '日程即将开始');
      expect(strings.todoReminderBody, '待办即将截止');
    });

    test('returns en strings for en locale', () async {
      final strings = await loadNotificationStrings(locale: const Locale('en'));
      expect(strings.eventReminderTitle, 'Event Reminder');
      expect(strings.todoReminderTitle, 'Task Reminder');
      expect(strings.eventReminderBody, 'Event starting soon');
      expect(strings.todoReminderBody, 'Task due soon');
    });

    test('reads persisted locale from SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({appLocalePrefKey: 'zh'});
      final strings = await loadNotificationStrings();
      expect(strings.eventReminderTitle, '日程提醒');
    });
  });

  group('clearRemindersProvider', () {
    test('cancels and deletes only the target parent reminders', () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      Future<int> addTodo(String summary) => testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: summary,
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      Future<int> addReminder(int todoId) => testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: DateTime.now().add(const Duration(hours: 2)),
            ),
          );
      final todoA = await addTodo('Target');
      final todoB = await addTodo('Other');
      final reminderA1 = await addReminder(todoA);
      final reminderA2 = await addReminder(todoA);
      final reminderB = await addReminder(todoB);
      await container.read(reminderReconcilerProvider).reconcileAll();
      await waitForNotifCalls(schedules: 3);
      reset(notifMock);
      cancelCalls = 0;
      scheduleCalls = 0;
      stubNotificationService();

      await container.read(clearRemindersProvider).call('todo', todoA);

      await waitForNotifCalls(cancels: 2);

      verify(() => notifMock.cancel(reminderA1)).called(1);
      verify(() => notifMock.cancel(reminderA2)).called(1);
      verifyNever(() => notifMock.cancel(reminderB));
      final remaining = await testDb.select(testDb.reminders).get();
      expect(remaining.map((r) => r.id), [reminderB]);
    });
  });

  group('active one-time reminder validation (01a2bd3e-fcd5)', () {
    final fixedNow = DateTime(2026, 12, 29, 22, 29, 0);
    final earlier = DateTime(2026, 12, 29, 22, 28, 59);
    final exactNow = DateTime(2026, 12, 29, 22, 29, 0);
    final future = DateTime(2026, 12, 29, 22, 30, 0);

    ProviderContainer makeFixedNowContainer() {
      final c = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(testDb),
          notificationServiceProvider.overrideWithValue(gateway),
          reminderNowProvider.overrideWithValue(() => fixedNow),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('pure helpers reject past and equal now, allow strictly future', () {
      expect(
        isActiveReminderTriggerAllowed(
          earlier,
          isRecurring: false,
          now: fixedNow,
        ),
        isFalse,
      );
      expect(
        isActiveReminderTriggerAllowed(
          exactNow,
          isRecurring: false,
          now: fixedNow,
        ),
        isFalse,
      );
      expect(
        isActiveReminderTriggerAllowed(
          future,
          isRecurring: false,
          now: fixedNow,
        ),
        isTrue,
      );
      expect(
        findPastOneTimeReminder(
          [future, exactNow],
          isRecurring: false,
          now: fixedNow,
        ),
        exactNow,
      );
      expect(
        findPastOneTimeReminder(
          [earlier, exactNow],
          isRecurring: true,
          now: fixedNow,
        ),
        isNull,
      );
      expect(
        () => requireFutureOneTimeReminder(
          exactNow,
          isRecurring: false,
          now: fixedNow,
        ),
        throwsA(isA<PastReminderTriggerException>()),
      );
      expect(
        () => requireFutureOneTimeReminder(
          earlier,
          isRecurring: true,
          now: fixedNow,
        ),
        returnsNormally,
      );
    });

    test('createReminderProvider rejects <= now for non-recurring todo', () async {
      final c = makeFixedNowContainer();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'One-time',
              dueDate: Value(future),
            ),
          );

      for (final invalid in [earlier, exactNow]) {
        await expectLater(
          () => c.read(createReminderProvider)(
            parentType: 'todo',
            parentId: todoId,
            triggerTime: invalid,
          ),
          throwsA(isA<PastReminderTriggerException>()),
        );
      }
      expect(await testDb.select(testDb.reminders).get(), isEmpty);
      expect(await testDb.select(testDb.syncOutbox).get(), isEmpty);

      final id = await c.read(createReminderProvider)(
        parentType: 'todo',
        parentId: todoId,
        triggerTime: future,
      );
      expect(id, greaterThan(0));
      expect(await testDb.select(testDb.reminders).get(), hasLength(1));
      expect(await testDb.select(testDb.syncOutbox).get(), hasLength(1));
    });

    test('createReminderProvider rejects <= now for non-recurring event', () async {
      final c = makeFixedNowContainer();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final eventId = await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Meeting',
              startDt: future,
              endDt: future.add(const Duration(hours: 1)),
            ),
          );

      await expectLater(
        () => c.read(createReminderProvider)(
          parentType: 'event',
          parentId: eventId,
          triggerTime: exactNow,
        ),
        throwsA(isA<PastReminderTriggerException>()),
      );
      expect(await testDb.select(testDb.reminders).get(), isEmpty);
      expect(await testDb.select(testDb.syncOutbox).get(), isEmpty);
    });

    test('recurring todo and event allow past anchor reminder trigger', () async {
      final c = makeFixedNowContainer();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Daily todo',
              dueDate: Value(exactNow),
              rrule: const Value('FREQ=DAILY'),
            ),
          );
      final eventId = await testDb
          .into(testDb.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calId,
              summary: 'Daily event',
              startDt: exactNow,
              endDt: exactNow.add(const Duration(hours: 1)),
              rrule: const Value('FREQ=DAILY'),
            ),
          );

      final todoReminderId = await c.read(createReminderProvider)(
        parentType: 'todo',
        parentId: todoId,
        triggerTime: earlier,
      );
      final eventReminderId = await c.read(createReminderProvider)(
        parentType: 'event',
        parentId: eventId,
        triggerTime: exactNow,
      );
      expect(todoReminderId, greaterThan(0));
      expect(eventReminderId, greaterThan(0));
    });

    test('updateReminderProvider rejects <= now on one-time record only', () async {
      final c = makeFixedNowContainer();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'One-time',
              dueDate: Value(future),
            ),
          );
      final reminderId = await c.read(createReminderProvider)(
        parentType: 'todo',
        parentId: todoId,
        triggerTime: future,
      );
      final outboxBefore = await testDb.select(testDb.syncOutbox).get();

      await expectLater(
        () => c.read(updateReminderProvider)(reminderId, exactNow),
        throwsA(isA<PastReminderTriggerException>()),
      );
      final row = await (testDb.select(
        testDb.reminders,
      )..where((t) => t.id.equals(reminderId))).getSingle();
      expect(row.triggerTime, future);
      expect(
        (await testDb.select(testDb.syncOutbox).get()).length,
        outboxBefore.length,
      );

      final nextFuture = future.add(const Duration(minutes: 5));
      await c.read(updateReminderProvider)(reminderId, nextFuture);
      final updated = await (testDb.select(
        testDb.reminders,
      )..where((t) => t.id.equals(reminderId))).getSingle();
      expect(updated.triggerTime, nextFuture);
    });

    test('ReminderWriter.add remains unblocked for sync replay and restore', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Historical',
              dueDate: Value(exactNow),
            ),
          );

      final id = await RecordScope.run(
        testDb,
        (tx) => ReminderWriter.add(
          testDb,
          tx,
          parentType: 'todo',
          parentId: todoId,
          triggerTime: earlier,
        ),
      );
      expect(id, greaterThan(0));
    });
  });
}
