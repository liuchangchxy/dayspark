import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/trash_retention_provider.dart';
import 'package:dayspark/domain/records/record_bus.dart';
import 'package:dayspark/domain/records/record_change.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late int calendarId;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    calendarId = (await db.select(db.calendars).getSingle()).id;
  });

  tearDown(() async {
    await db.close();
  });

  Future<int> insertTodo(
    String summary, {
    DateTime? deletedAt,
    String? syncId,
  }) => db
      .into(db.todos)
      .insert(
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          deletedAt: Value(deletedAt),
          syncId: Value(syncId),
        ),
      );

  Future<int> insertEvent(
    String summary, {
    DateTime? deletedAt,
    String? syncId,
  }) => db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          calendarId: calendarId,
          summary: summary,
          startDt: DateTime(2026, 12, 20, 9),
          endDt: DateTime(2026, 12, 20, 10),
          deletedAt: Value(deletedAt),
          syncId: Value(syncId),
        ),
      );

  group('purgeTrashBefore', () {
    test('removes rows strictly before the cutoff and keeps boundary and '
        'newer rows', () async {
      final cutoff = DateTime(2026, 12, 25, 12);
      final oldTodo = await insertTodo(
        'old todo',
        deletedAt: cutoff.subtract(const Duration(seconds: 1)),
      );
      final boundaryTodo = await insertTodo('boundary todo', deletedAt: cutoff);
      final recentTodo = await insertTodo(
        'recent todo',
        deletedAt: cutoff.add(const Duration(seconds: 1)),
      );
      final liveTodo = await insertTodo('live todo');
      final oldEvent = await insertEvent(
        'old event',
        deletedAt: cutoff.subtract(const Duration(days: 1)),
      );
      final boundaryEvent = await insertEvent(
        'boundary event',
        deletedAt: cutoff,
      );
      final recentEvent = await insertEvent(
        'recent event',
        deletedAt: cutoff.add(const Duration(seconds: 1)),
      );
      final liveEvent = await insertEvent('live event');

      final purged = await purgeTrashBefore(db, cutoff);

      expect(purged, 2);
      final todoIds = (await db.select(db.todos).get()).map((t) => t.id).toSet();
      expect(todoIds, {boundaryTodo, recentTodo, liveTodo});
      expect(todoIds.contains(oldTodo), isFalse);
      final eventIds = (await db.select(db.events).get())
          .map((e) => e.id)
          .toSet();
      expect(eventIds, {boundaryEvent, recentEvent, liveEvent});
      expect(eventIds.contains(oldEvent), isFalse);
    });

    test('hard-delete path removes children, allocations and instance states '
        'and enqueues outbox delete facts', () async {
      final tagId = await db
          .into(db.tags)
          .insert(
            TagsCompanion.insert(name: 'work', syncId: const Value('tag-sync')),
          );
      final todoId = await insertTodo(
        'doomed',
        deletedAt: DateTime(2026, 1, 1),
        syncId: 'todo-sync',
      );
      await db
          .into(db.todoTags)
          .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
      await db
          .into(db.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: DateTime(2030, 1, 1, 8),
              syncId: const Value('rem-sync'),
              parentSyncId: const Value('todo-sync'),
            ),
          );
      await db
          .into(db.attachments)
          .insert(
            AttachmentsCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              filePath: '',
              fileName: 'brief.pdf',
              syncId: const Value('att-sync'),
              parentSyncId: const Value('todo-sync'),
            ),
          );
      final allocationId = await db
          .into(db.taskAllocations)
          .insert(
            TaskAllocationsCompanion.insert(
              todoId: Value(todoId),
              todoSyncId: const Value('todo-sync'),
              startAt: DateTime.utc(2026, 1, 2, 9),
              endAt: DateTime.utc(2026, 1, 2, 10),
              syncId: const Value('alloc-sync'),
            ),
          );
      final stateId = await db
          .into(db.taskInstanceStates)
          .insert(
            TaskInstanceStatesCompanion.insert(
              syncId: 'state-sync',
              todoSyncId: 'todo-sync',
              todoId: Value(todoId),
              occurrenceId: 'v2:DATE:2026-01-02',
            ),
          );
      final eventId = await insertEvent(
        'doomed event',
        deletedAt: DateTime(2026, 1, 1),
        syncId: 'event-sync',
      );

      final batches = <List<RecordChange>>[];
      final sub = RecordBus.of(db).changes.listen(batches.add);
      addTearDown(sub.cancel);

      await purgeTrashBefore(db, DateTime(2026, 2, 1));

      expect(await db.select(db.todos).get(), isEmpty);
      expect(await db.select(db.events).get(), isEmpty);
      expect(
        await (db.select(
          db.taskAllocations,
        )..where((row) => row.id.equals(allocationId))).get(),
        isEmpty,
      );
      expect(
        await (db.select(
          db.taskInstanceStates,
        )..where((row) => row.id.equals(stateId))).get(),
        isEmpty,
      );
      expect(await db.select(db.reminders).get(), isEmpty);
      expect(await db.select(db.attachments).get(), isEmpty);
      expect(await db.select(db.todoTags).get(), isEmpty);

      final ops = await db.select(db.syncOutbox).get();
      Map<String, SyncOutboxEntry> byRecord() => {
        for (final op in ops) op.recordId: op,
      };
      final byId = byRecord();
      expect(byId['todo-sync']!.op, 'delete');
      expect(jsonDecode(byId['todo-sync']!.payloadJson!), {'hardDelete': true});
      expect(byId['event-sync']!.op, 'delete');
      expect(byId['rem-sync']!.op, 'delete');
      expect(byId['att-sync']!.op, 'delete');
      expect(byId['alloc-sync']!.op, 'delete');
      expect(byId['state-sync']!.op, 'delete');
      expect(byId['tagassoc_todo_todo-sync_tag-sync']!.op, 'delete');

      // Removed records are published on the bus so the reminder reconciler
      // can cancel scheduled notifications.
      await pumpEventQueue();
      final removed = batches.expand((batch) => batch).whereType<RecordRemoved>();
      expect(
        removed.any(
          (change) =>
              change.type == RecordType.todo && change.localId == todoId,
        ),
        isTrue,
      );
      expect(
        removed.any(
          (change) =>
              change.type == RecordType.event && change.localId == eventId,
        ),
        isTrue,
      );
    });
  });

  group('runTrashRetentionIfDue', () {
    test('runs once per civil day and uses the configured retention', () async {
      final now = DateTime(2026, 12, 25, 10);
      final oldTodo = await insertTodo(
        'deleted 8 days ago',
        deletedAt: now.subtract(const Duration(days: 8)),
      );
      final recentTodo = await insertTodo(
        'deleted 6 days ago',
        deletedAt: now.subtract(const Duration(days: 6)),
      );
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'live',
            ),
          );

      // Default retention is 30 days: nothing is due yet.
      expect(await runTrashRetentionIfDue(db, now: now), 0);
      expect(await db.select(db.todos).get(), hasLength(3));

      // A 7-day retention purges only the 8-day-old row; the 6-day-old row
      // and the live row stay.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(kTrashRetentionDaysPrefKey, 7);
      await prefs.remove(kTrashRetentionLastRunKey);
      expect(await runTrashRetentionIfDue(db, now: now), 1);
      final remaining = (await db.select(db.todos).get())
          .map((t) => t.id)
          .toSet();
      expect(remaining, isNot(contains(oldTodo)));
      expect(remaining, contains(recentTodo));
      expect(remaining, hasLength(2));

      // Same civil day: the sweep does not run again even after another row
      // becomes due.
      await insertTodo(
        'deleted 9 days ago',
        deletedAt: now.subtract(const Duration(days: 9)),
      );
      expect(await runTrashRetentionIfDue(db, now: now), 0);

      // Next day: it runs again.
      expect(
        await runTrashRetentionIfDue(
          db,
          now: now.add(const Duration(days: 1)),
        ),
        1,
      );
    });

    test('retention 0 disables automatic cleanup', () async {
      final now = DateTime(2026, 12, 25, 10);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(kTrashRetentionDaysPrefKey, 0);
      await insertTodo(
        'ancient',
        deletedAt: DateTime(2020, 1, 1),
      );

      expect(await runTrashRetentionIfDue(db, now: now), 0);
      expect(await db.select(db.todos).get(), hasLength(1));
      expect(prefs.getString(kTrashRetentionLastRunKey), '2026-12-25');
    });
  });

  group('providers', () {
    test('retention preference persists and purgeExpiredTrashProvider '
        'applies it immediately', () async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);

      await container.read(trashRetentionDaysProvider.notifier).set(7);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kTrashRetentionDaysPrefKey), 7);
      expect(container.read(trashRetentionDaysProvider), 7);

      await insertTodo(
        'expired',
        deletedAt: DateTime.now().subtract(const Duration(days: 8)),
      );
      await insertTodo(
        'recent',
        deletedAt: DateTime.now().subtract(const Duration(days: 6)),
      );

      expect(await container.read(purgeExpiredTrashProvider)(), 1);
      final remaining = await db.select(db.todos).get();
      expect(remaining.map((t) => t.summary), ['recent']);
    });

    test('runtime provider sweeps on cold start', () async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      await insertTodo(
        'expired',
        deletedAt: DateTime.now().subtract(const Duration(days: 40)),
      );

      container.read(trashRetentionRuntimeProvider);
      await pumpEventQueue(times: 20);

      expect(await db.select(db.todos).get(), isEmpty);
    });

    test('soft-deleted todo is only purged after the cutoff', () async {
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
      final id = await insertTodo('fresh trash');
      await RecordScope.run(db, (tx) => TodoWriter.softDelete(db, tx, id));
      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(id))).getSingle();
      expect(row.deletedAt, isNotNull);

      final cutoff = row.deletedAt!.subtract(const Duration(seconds: 1));
      expect(await purgeTrashBefore(db, cutoff), 0);
      expect(await db.select(db.todos).get(), hasLength(1));

      expect(
        await purgeTrashBefore(db, row.deletedAt!.add(const Duration(seconds: 1))),
        1,
      );
      expect(await db.select(db.todos).get(), isEmpty);
    });
  });
}
