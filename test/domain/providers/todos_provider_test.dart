import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/record_bus_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/todo_hierarchy.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/notification_gateway_adapter.dart';

class _MockNotificationService extends Mock implements NotificationService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late AppDatabase testDb;
  late _MockNotificationService notifMock;
  late TestNotificationGateway gateway;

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

  group('todosProvider', () {
    test('allTodosProvider returns non-deleted todos', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));

      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Pending task',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
            ),
          );
      await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Done task',
              priority: const Value(5),
              status: const Value('COMPLETED'),
            ),
          );

      final todos = await container.read(allTodosProvider.future);
      expect(todos.length, 2);
    });

    test('createTodoProvider inserts a new todo', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));

      final id = await container
          .read(createTodoProvider)
          .call(
            calendarId: calId,
            summary: 'New Todo',
            priority: 3,
            status: 'NEEDS-ACTION',
          );

      expect(id, greaterThan(0));

      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(todo.summary, 'New Todo');
    });

    test('completeTodoProvider marks a todo as completed', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));

      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'To complete',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
            ),
          );

      await container
          .read(toggleTodoProvider)
          .call(id: todoId, isCompleted: true);

      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.status, 'COMPLETED');
    });

    test('deleteTodoProvider soft-deletes a todo', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));

      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'To delete',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
            ),
          );

      await container.read(deleteTodoProvider).call(todoId);

      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.deletedAt != null, true);
    });

    test('deleteTodoProvider cascades soft-delete to children', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));

      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
            ),
          );
      final otherId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Unrelated',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
            ),
          );

      await container.read(deleteTodoProvider).call(parentId);

      final rows = await testDb.select(testDb.todos).get();
      final parent = rows.firstWhere((t) => t.id == parentId);
      final child = rows.firstWhere((t) => t.id == childId);
      final other = rows.firstWhere((t) => t.id == otherId);
      expect(parent.deletedAt != null, true);
      expect(child.deletedAt != null, true);
      expect(child.deletedAt, parent.deletedAt);
      expect(other.deletedAt == null, true);

      final trashed = await testDb.todosDao.watchDeleted().first;
      expect(trashed.map((t) => t.id), containsAll([parentId, childId]));
    });

    test('restoreTodoProvider clears deletedAt', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              deletedAt: Value(DateTime.now()),
            ),
          );

      await container.read(restoreTodoProvider).call(todoId);

      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.deletedAt == null, true);
    });

    test('restoreTodoProvider cascades restore to children', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
            ),
          );
      final otherId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Unrelated trashed',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              deletedAt: Value(DateTime.now()),
            ),
          );

      await container.read(deleteTodoProvider).call(parentId);
      var trashed = await testDb.todosDao.watchDeleted().first;
      expect(trashed.map((t) => t.id), containsAll([parentId, childId]));

      await container.read(restoreTodoProvider).call(parentId);

      final rows = await testDb.select(testDb.todos).get();
      final parent = rows.firstWhere((t) => t.id == parentId);
      final child = rows.firstWhere((t) => t.id == childId);
      final other = rows.firstWhere((t) => t.id == otherId);
      expect(parent.deletedAt == null, true);
      expect(child.deletedAt == null, true);
      expect(other.deletedAt != null, true);

      trashed = await testDb.todosDao.watchDeleted().first;
      expect(trashed.map((t) => t.id), isNot(contains(parentId)));
      expect(trashed.map((t) => t.id), isNot(contains(childId)));
      expect(trashed.map((t) => t.id), contains(otherId));

      final activeRoots = await testDb.todosDao.watchAllNotDeleted().first;
      expect(activeRoots.map((t) => t.id), contains(parentId));
      final visibleChildren = await testDb.todosDao
          .watchSubtasks(parentId)
          .first;
      expect(visibleChildren.map((t) => t.id), contains(childId));
    });

    test(
      'restoreTodoProvider restores a trashed parent of the restored child',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      // Hierarchy 1: root parent + child, both trashed (after cascade delete).
      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed root parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime.now().add(const Duration(days: 1))),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
              dueDate: Value(DateTime.now().add(const Duration(days: 1))),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final otherId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Unrelated trashed',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final parentReminder = RemindersCompanion(
        parentType: const Value('todo'),
        parentId: Value(parentId),
        triggerTime: Value(DateTime.now().add(const Duration(hours: 4))),
      );
      final parentReminderId = await testDb
          .into(testDb.reminders)
          .insert(parentReminder);
        final parentReminderRow = await (testDb.select(
          testDb.reminders,
        )..where((r) => r.id.equals(parentReminderId))).getSingle();

      await container.read(restoreTodoProvider).call(childId);

      await waitForNotifCalls(schedules: 1);

      final rows = await testDb.select(testDb.todos).get();
      final parent = rows.firstWhere((t) => t.id == parentId);
      final child = rows.firstWhere((t) => t.id == childId);
      final other = rows.firstWhere((t) => t.id == otherId);
      expect(parent.deletedAt == null, true);
      expect(child.deletedAt == null, true);
      expect(other.deletedAt != null, true);
      final activeRoots = await testDb.todosDao.watchAllNotDeleted().first;
      expect(activeRoots.map((t) => t.id), containsAll([parentId]));
        final visibleChildren = await testDb.todosDao
            .watchSubtasks(parentId)
            .first;
      expect(visibleChildren.map((t) => t.id), contains(childId));
      verify(
        () => notifMock.scheduleFromReminder(
          parentReminderRow,
          eventReminderTitle: any(named: 'eventReminderTitle'),
          todoReminderTitle: any(named: 'todoReminderTitle'),
          eventReminderBody: any(named: 'eventReminderBody'),
          todoReminderBody: any(named: 'todoReminderBody'),
        ),
      ).called(1);

      // Hierarchy 2: restore walks up the entire deleted ancestor chain
      // without touching unrelated trashed branches.
      final grandparentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed grandparent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final middleId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed middle parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(grandparentId),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final leafId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed leaf',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(middleId),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final unrelatedTrashedId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Unrelated trashed branch',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              deletedAt: Value(DateTime.now()),
            ),
          );

      await container.read(restoreTodoProvider).call(leafId);

      final rows2 = await testDb.select(testDb.todos).get();
      final grandparent = rows2.firstWhere((t) => t.id == grandparentId);
      final middle = rows2.firstWhere((t) => t.id == middleId);
      final leaf = rows2.firstWhere((t) => t.id == leafId);
      final unrelatedTrashed = rows2.firstWhere(
        (t) => t.id == unrelatedTrashedId,
      );
      expect(grandparent.deletedAt == null, true);
      expect(middle.deletedAt == null, true);
      expect(leaf.deletedAt == null, true);
      expect(unrelatedTrashed.deletedAt != null, true);
      },
    );

    test(
      'deleteTodoProvider cancels notifications for parent and children',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
                dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
                dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      final otherId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Unrelated',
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
      final parentReminderId = await addReminder(parentId);
      final childReminderId = await addReminder(childId);
      final otherReminderId = await addReminder(otherId);
        await container.read(reminderReconcilerProvider).reconcileAll();
        await waitForNotifCalls(schedules: 3);
        reset(notifMock);
        cancelCalls = 0;
        scheduleCalls = 0;
        stubNotificationService();

      await container.read(deleteTodoProvider).call(parentId);

      await waitForNotifCalls(cancels: 2);

      verify(() => notifMock.cancel(parentReminderId)).called(1);
      verify(() => notifMock.cancel(childReminderId)).called(1);
      verifyNever(() => notifMock.cancel(otherReminderId));
      },
    );

    test(
      'toggleTodoProvider complete cancels reminder notifications',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'To complete',
              priority: const Value(5),
              status: const Value('NEEDS-ACTION'),
                dueDate: Value(DateTime.now().add(const Duration(hours: 2))),
            ),
          );
      final reminderId = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: DateTime.now().add(const Duration(hours: 1)),
            ),
          );
        await container.read(reminderReconcilerProvider).reconcileAll();
        await waitForNotifCalls(schedules: 1);
        reset(notifMock);
        cancelCalls = 0;
        scheduleCalls = 0;
        stubNotificationService();

      await container
          .read(toggleTodoProvider)
          .call(id: todoId, isCompleted: true);

      await waitForNotifCalls(cancels: 1);

      verify(() => notifMock.cancel(reminderId)).called(1);
      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.status, 'COMPLETED');
      },
    );

    test(
      'toggleTodoProvider incomplete reschedules reminder notifications',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'To reopen',
              priority: const Value(5),
              status: const Value('COMPLETED'),
              dueDate: Value(DateTime.now().add(const Duration(days: 1))),
            ),
          );
      final triggerTime = DateTime.now().add(const Duration(hours: 3));
      final reminderId = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: triggerTime,
            ),
          );
      final reminder = await (testDb.select(
        testDb.reminders,
      )..where((t) => t.id.equals(reminderId))).getSingle();

      await container
          .read(toggleTodoProvider)
          .call(id: todoId, isCompleted: false);

      await waitForNotifCalls(schedules: 1);

      verify(
        () => notifMock.scheduleFromReminder(
          reminder,
          eventReminderTitle: any(named: 'eventReminderTitle'),
          todoReminderTitle: any(named: 'todoReminderTitle'),
          eventReminderBody: any(named: 'eventReminderBody'),
          todoReminderBody: any(named: 'todoReminderBody'),
        ),
      ).called(1);
      verifyNever(() => notifMock.cancel(reminderId));
      final todo = await (testDb.select(
        testDb.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(todo.status, 'NEEDS-ACTION');
      },
    );

    test(
      'restoreTodoProvider reschedules reminders of restored todos',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime.now().add(const Duration(days: 1))),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Trashed child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
              dueDate: Value(DateTime.now().add(const Duration(days: 1))),
              deletedAt: Value(DateTime.now()),
            ),
          );
      final triggerTime = DateTime.now().add(const Duration(hours: 5));
      Future<int> addReminder(int todoId) => testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: triggerTime,
            ),
          );
      final parentReminderId = await addReminder(parentId);
      final childReminderId = await addReminder(childId);
      final parentReminder = await (testDb.select(
        testDb.reminders,
      )..where((t) => t.id.equals(parentReminderId))).getSingle();
      final childReminder = await (testDb.select(
        testDb.reminders,
      )..where((t) => t.id.equals(childReminderId))).getSingle();

      await container.read(restoreTodoProvider).call(parentId);

      await waitForNotifCalls(schedules: 2);

      verify(
        () => notifMock.scheduleFromReminder(
          parentReminder,
          eventReminderTitle: any(named: 'eventReminderTitle'),
          todoReminderTitle: any(named: 'todoReminderTitle'),
          eventReminderBody: any(named: 'eventReminderBody'),
          todoReminderBody: any(named: 'todoReminderBody'),
        ),
      ).called(1);
      verify(
        () => notifMock.scheduleFromReminder(
          childReminder,
          eventReminderTitle: any(named: 'eventReminderTitle'),
          todoReminderTitle: any(named: 'todoReminderTitle'),
          eventReminderBody: any(named: 'eventReminderBody'),
          todoReminderBody: any(named: 'todoReminderBody'),
        ),
      ).called(1);
      },
    );

    test(
      'permanentDeleteTodoProvider cancels reminder notifications',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Forever gone',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
                dueDate: Value(DateTime.now().add(const Duration(hours: 2))),
            ),
          );
      final reminderId = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: DateTime.now().add(const Duration(hours: 1)),
            ),
          );
        // Put it in the OS first, then trash it without a reconcile: permanent
        // delete must cancel the notification the OS still holds.
        await container.read(reminderReconcilerProvider).reconcileAll();
        await waitForNotifCalls(schedules: 1);
        await (testDb.update(testDb.todos)..where((t) => t.id.equals(todoId)))
            .write(TodosCompanion(deletedAt: Value(DateTime.now())));
        reset(notifMock);
        cancelCalls = 0;
        scheduleCalls = 0;
        stubNotificationService();

      await container.read(permanentDeleteTodoProvider).call(todoId);

      await waitForNotifCalls(cancels: 1);

      verify(() => notifMock.cancel(reminderId)).called(1);
      final reminders = await testDb.select(testDb.reminders).get();
      expect(reminders, isEmpty);
      },
    );

    test(
        'permanentDeleteTodoProvider cascades to direct children and their rows',
        () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final tagId = await testDb
          .into(testDb.tags)
          .insert(TagsCompanion.insert(name: 'Tag'));
      final parentId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Doomed parent',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
                dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      final childId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Doomed child',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              parentId: Value(parentId),
                dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      final otherId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Survivor',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
                dueDate: Value(DateTime.now().add(const Duration(hours: 3))),
            ),
          );
      await testDb
          .into(testDb.todoTags)
          .insert(TodoTagsCompanion.insert(todoId: childId, tagId: tagId));
        await testDb
            .into(testDb.attachments)
            .insert(
            AttachmentsCompanion.insert(
              parentType: 'todo',
              parentId: childId,
              filePath: '/tmp/child.txt',
              fileName: 'child.txt',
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
      final parentReminderId = await addReminder(parentId);
      final childReminderId = await addReminder(childId);
      final otherReminderId = await addReminder(otherId);
        await container.read(reminderReconcilerProvider).reconcileAll();
        await waitForNotifCalls(schedules: 3);
        await (testDb.update(testDb.todos)
              ..where((t) => t.id.isIn([parentId, childId])))
            .write(TodosCompanion(deletedAt: Value(DateTime.now())));
        reset(notifMock);
        cancelCalls = 0;
        scheduleCalls = 0;
        stubNotificationService();

      await container.read(permanentDeleteTodoProvider).call(parentId);

      await waitForNotifCalls(cancels: 2);

      final todos = await testDb.select(testDb.todos).get();
      expect(todos.map((t) => t.id), [otherId]);
      final todoTags = await testDb.select(testDb.todoTags).get();
      expect(todoTags, isEmpty);
      final attachments = await testDb.select(testDb.attachments).get();
      expect(attachments, isEmpty);
      final reminders = await testDb.select(testDb.reminders).get();
      expect(reminders.map((r) => r.id), [otherReminderId]);
      verify(() => notifMock.cancel(parentReminderId)).called(1);
      verify(() => notifMock.cancel(childReminderId)).called(1);
      verifyNever(() => notifMock.cancel(otherReminderId));
      },
    );

    test('emptyTrashProvider cancels reminders of trashed todos', () async {
      await wireReconciler();
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final trashedId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'In trash',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime.now().add(const Duration(hours: 2))),
            ),
          );
      final activeId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Active',
              priority: const Value(1),
              status: const Value('NEEDS-ACTION'),
              dueDate: Value(DateTime.now().add(const Duration(hours: 2))),
            ),
          );
      final trashedReminderId = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: trashedId,
              triggerTime: DateTime.now().add(const Duration(hours: 1)),
            ),
          );
      final activeReminderId = await testDb
          .into(testDb.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: activeId,
              triggerTime: DateTime.now().add(const Duration(hours: 1)),
            ),
          );
      await container.read(reminderReconcilerProvider).reconcileAll();
      await waitForNotifCalls(schedules: 2);
      await (testDb.update(testDb.todos)..where((t) => t.id.equals(trashedId)))
          .write(TodosCompanion(deletedAt: Value(DateTime.now())));
      reset(notifMock);
      cancelCalls = 0;
      scheduleCalls = 0;
      stubNotificationService();

      await container.read(emptyTrashProvider).call();

      await waitForNotifCalls(cancels: 1);

      verify(() => notifMock.cancel(trashedReminderId)).called(1);
      verifyNever(() => notifMock.cancel(activeReminderId));
      final todos = await testDb.select(testDb.todos).get();
      expect(todos.map((t) => t.id), [activeId]);
    });
  });

  group('todoHierarchyProvider', () {
    Future<TodoHierarchy> readHierarchy() async {
      await container.read(allTodosIncludingSubtasksProvider.future);
      return container.read(todoHierarchyProvider).requireValue;
    }

    test(
      'aggregates 4-level hierarchy, keeps completed ancestor descendants visible, and excludes completed/cancelled/deleted from incomplete',
      () async {
        final calId = await testDb
            .into(testDb.calendars)
            .insert(CalendarsCompanion.insert(name: 'Test'));

        Future<int> insertTodo(
          String summary, {
          int? parentId,
          String status = 'NEEDS-ACTION',
          String? spaceId,
          DateTime? deletedAt,
        }) {
          return testDb
              .into(testDb.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calId,
                  summary: summary,
                  status: Value(status),
                  parentId: Value(parentId),
                  spaceId: spaceId == null
                      ? const Value.absent()
                      : Value(spaceId),
                  deletedAt: Value(deletedAt),
                ),
              );
        }

        final rootId = await insertTodo('Root', status: 'COMPLETED');
        final phaseId = await insertTodo('Phase', parentId: rootId);
        final taskId = await insertTodo(
          'Task',
          parentId: phaseId,
          status: 'IN-PROCESS',
        );
        final subOpenId = await insertTodo('Sub open', parentId: taskId);
        final subDoneId = await insertTodo(
          'Sub done',
          parentId: taskId,
          status: 'COMPLETED',
        );
        final subCancelledId = await insertTodo(
          'Sub cancelled',
          parentId: taskId,
          status: 'CANCELLED',
        );
        final subDeletedId = await insertTodo(
          'Sub deleted',
          parentId: taskId,
          deletedAt: DateTime(2026, 12, 29),
        );
        final subUnderDeletedId = await insertTodo(
          'Child under deleted',
          parentId: subDeletedId,
        );

        final hierarchy = await readHierarchy();

        // Completed ancestor and orphan child under deleted parent stay visible.
        expect(
          hierarchy.byId.keys,
          unorderedEquals([
            rootId,
            phaseId,
            taskId,
            subOpenId,
            subDoneId,
            subCancelledId,
            subUnderDeletedId,
          ]),
        );
        expect(hierarchy.byId.containsKey(subDeletedId), isFalse);

        // Task has 3 live direct children: open, done, cancelled (deleted excluded).
        expect(
          hierarchy.statsFor(taskId),
          const TodoDescendantStats(total: 3, incomplete: 1),
        );
        expect(
          hierarchy.statsFor(phaseId),
          const TodoDescendantStats(total: 4, incomplete: 2),
        );
        // Root is COMPLETED itself, but descendants are still aggregated.
        expect(
          hierarchy.statsFor(rootId),
          const TodoDescendantStats(total: 5, incomplete: 3),
        );
        expect(
          hierarchy.statsFor(subOpenId),
          const TodoDescendantStats.empty(),
        );
        expect(
          hierarchy.statsFor(subUnderDeletedId),
          const TodoDescendantStats.empty(),
        );

        // Ancestor paths are root -> parent and exclude self.
        expect(
          hierarchy.ancestorPath(subOpenId).map((t) => t.id),
          [rootId, phaseId, taskId],
        );
        expect(
          hierarchy.ancestorPath(phaseId).map((t) => t.id),
          [rootId],
        );
        expect(hierarchy.ancestorPath(rootId), isEmpty);
        // Orphan parent (deleted) stops ancestor tracing without dropping the row.
        expect(hierarchy.ancestorPath(subUnderDeletedId), isEmpty);

        // subtasksProvider keeps direct non-deleted children semantics.
        final directChildren = await container.read(
          subtasksProvider(phaseId).future,
        );
        expect(directChildren.map((t) => t.id), [taskId]);
      },
    );

    test(
      'handles missing parent, self-loop, and multi-node cycles without hanging or self-counting',
      () async {
        final calId = await testDb
            .into(testDb.calendars)
            .insert(CalendarsCompanion.insert(name: 'Test'));

        Future<int> insertTodo(String summary, {int? parentId}) {
          return testDb
              .into(testDb.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calId,
                  summary: summary,
                  parentId: Value(parentId),
                ),
              );
        }

        final orphanId = await insertTodo('Orphan', parentId: 999999);
        final selfLoopId = await insertTodo('Self');
        await (testDb.update(testDb.todos)
              ..where((t) => t.id.equals(selfLoopId)))
            .write(TodosCompanion(parentId: Value(selfLoopId)));

        final cycleA = await insertTodo('Cycle A');
        final cycleB = await insertTodo('Cycle B', parentId: cycleA);
        final cycleC = await insertTodo('Cycle C', parentId: cycleB);
        await (testDb.update(testDb.todos)..where((t) => t.id.equals(cycleA)))
            .write(TodosCompanion(parentId: Value(cycleC)));
        final cycleLeaf = await insertTodo('Cycle leaf', parentId: cycleB);

        final hierarchy = await readHierarchy();

        expect(
          hierarchy.byId.keys,
          containsAll([orphanId, selfLoopId, cycleA, cycleB, cycleC, cycleLeaf]),
        );

        expect(hierarchy.ancestorPath(orphanId), isEmpty);
        expect(hierarchy.statsFor(orphanId), const TodoDescendantStats.empty());

        expect(hierarchy.ancestorPath(selfLoopId), isEmpty);
        expect(
          hierarchy.statsFor(selfLoopId),
          const TodoDescendantStats.empty(),
        );
        expect(hierarchy.childrenOf(selfLoopId), isEmpty);

        // Multi-node cycle terminates cleanly and excludes self from stats and path.
        expect(
          hierarchy.ancestorPath(cycleA).map((t) => t.id),
          isNot(contains(cycleA)),
        );
        expect(
          hierarchy.ancestorPath(cycleA).map((t) => t.id),
          [cycleB, cycleC],
        );
        expect(hierarchy.statsFor(cycleA).total, lessThanOrEqualTo(3));
        expect(hierarchy.statsFor(cycleB).total, lessThanOrEqualTo(3));
        expect(hierarchy.statsFor(cycleC).total, lessThanOrEqualTo(3));
        expect(
          hierarchy.statsFor(cycleLeaf),
          const TodoDescendantStats.empty(),
        );
        expect(
          hierarchy.ancestorPath(cycleLeaf).map((t) => t.id),
          [cycleC, cycleA, cycleB],
        );
      },
    );

    test(
      'stops ancestorPath at space boundaries and treats null space as personal',
      () async {
        final calId = await testDb
            .into(testDb.calendars)
            .insert(CalendarsCompanion.insert(name: 'Test'));

        Future<int> insertTodo(
          String summary, {
          int? parentId,
          String? spaceId,
        }) {
          return testDb
              .into(testDb.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calId,
                  summary: summary,
                  parentId: Value(parentId),
                  spaceId: Value(spaceId),
                ),
              );
        }

        final personalRootId = await insertTodo(
          'Personal root',
          spaceId: 'personal',
        );
        final nullSpaceMidId = await insertTodo(
          'Null space mid',
          parentId: personalRootId,
          spaceId: null,
        );
        final personalLeafId = await insertTodo(
          'Personal leaf',
          parentId: nullSpaceMidId,
          spaceId: 'personal',
        );

        final workParentId = await insertTodo(
          'Work parent',
          parentId: personalRootId,
          spaceId: 'work',
        );
        final workChildId = await insertTodo(
          'Work child',
          parentId: workParentId,
          spaceId: 'work',
        );
        final leakedPersonalGrandchildId = await insertTodo(
          'Personal grandchild under work',
          parentId: workParentId,
          spaceId: 'personal',
        );

        final hierarchy = await readHierarchy();

        // null spaceId normalizes to 'personal', so the chain stays intact.
        expect(
          hierarchy.ancestorPath(personalLeafId).map((t) => t.id),
          [personalRootId, nullSpaceMidId],
        );

        // Work parent under personal root hides the personal root.
        expect(hierarchy.ancestorPath(workParentId), isEmpty);
        // Work child shows only work parent, stopping at the personal root.
        expect(
          hierarchy.ancestorPath(workChildId).map((t) => t.id),
          [workParentId],
        );
        // Personal grandchild under work parent shows no cross-space parent title.
        expect(hierarchy.ancestorPath(leakedPersonalGrandchildId), isEmpty);
      },
    );

    test('liveTodoProvider emits null after soft delete', () async {
      final calId = await testDb
          .into(testDb.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await testDb
          .into(testDb.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Watch me',
            ),
          );

      final sub = container.listen<AsyncValue<Todo?>>(
        liveTodoProvider(todoId),
        (_, _) {},
      );
      addTearDown(sub.close);

      final initial = await container.read(liveTodoProvider(todoId).future);
      expect(initial?.id, todoId);

      await container.read(deleteTodoProvider).call(todoId);
      await waitUntil(() => sub.read().valueOrNull == null);

      expect(sub.read().valueOrNull == null, true);
    });
  });
}
