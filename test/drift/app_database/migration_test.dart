// dart format width=80
// ignore_for_file: unused_local_variable, unused_import
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as raw_sql;
import 'generated/schema.dart';

import 'generated/schema_v8.dart' as v8;
import 'generated/schema_v9.dart' as v9;
import 'generated/schema_v10.dart' as v10;
import 'generated/schema_v11.dart' as v11;
import 'generated/schema_v18.dart' as v15;
import 'generated/schema_v20.dart' as v20;
import 'generated/schema_v21.dart' as v21;
import 'generated/schema_v22.dart' as v22;
import 'generated/schema_v25.dart' as v25;
import 'generated/schema_v26.dart' as v26;
import 'generated/schema_v27.dart' as v27;

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late SchemaVerifier verifier;

  setUpAll(() {
    verifier = SchemaVerifier(GeneratedHelper());
  });

  group('simple database migrations', () {
    // These simple tests verify all possible schema updates with a simple (no
    // data) migration. This is a quick way to ensure that written database
    // migrations properly alter the schema. AppDatabase always migrates
    // fully to its current schemaVersion, so each known starting version is
    // only validated against the latest schema — intermediate targets would
    // demand step-wise migrations the app does not implement.
    const versions = GeneratedHelper.versions;
    final latest = versions.last;
    for (final fromVersion in versions.take(versions.length - 1)) {
      group('from $fromVersion', () {
        test('to $latest', () async {
          final schema = await verifier.schemaAt(fromVersion);
          final db = AppDatabase(schema.newConnection());
          await verifier.migrateAndValidate(db, latest);
          await db.close();
        });
      });
    }
  });

  test('migration from v8 to v9 does not corrupt data', () async {
    // v9 adds events/todos sync_id + server_rev (NULL/0 for rows that were
    // never enqueued) and the sync_outbox table; everything else must come
    // through untouched.
    final eventStart = DateTime.utc(2026, 5, 1, 10);
    final eventEnd = DateTime.utc(2026, 5, 1, 11);
    final rowTime = DateTime.utc(2026, 1, 1);
    final dueDate = DateTime.utc(2026, 6, 1);
    int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;

    final oldCalendarsData = <v8.CalendarsData>[
      const v8.CalendarsData(
        id: 1,
        name: 'Work',
        color: '#FF0000',
        timezone: 'Asia/Shanghai',
        lastSyncedAt: null,
        isActive: 1,
        sortOrder: 2,
      ),
    ];
    final expectedNewCalendarsData = <v27.CalendarsData>[
      const v27.CalendarsData(
        id: 1,
        name: 'Work',
        color: '#FF0000',
        timezone: 'Asia/Shanghai',
        lastSyncedAt: null,
        isActive: 1,
        sortOrder: 2,
        // v17 stamps the single existing calendar as the default; v19 adds
        // the server revision used by the calendar entity push.
        isDefault: 1,
        syncId: null,
        serverRev: 0,
      ),
    ];

    final oldEventsData = <v8.EventsData>[
      v8.EventsData(
        id: 1,
        calendarId: 1,
        summary: 'Meeting',
        startDt: secs(eventStart),
        endDt: secs(eventEnd),
        isAllDay: 0,
        description: 'Discuss roadmap',
        createdAt: secs(rowTime),
        updatedAt: secs(rowTime),
      ),
    ];
    final expectedNewEventsData = <v27.EventsData>[
      v27.EventsData(
        id: 1,
        calendarId: 1,
        summary: 'Meeting',
        startDt: secs(eventStart),
        endDt: secs(eventEnd),
        isAllDay: 0,
        description: 'Discuss roadmap',
        createdAt: secs(rowTime),
        updatedAt: secs(rowTime),
        syncId: null,
        icsUid: null,
        serverRev: 0,
      ),
    ];

    final oldTodosData = <v8.TodosData>[
      v8.TodosData(
        id: 1,
        calendarId: 1,
        summary: 'Buy milk',
        dueDate: secs(dueDate),
        priority: 3,
        status: 'NEEDS-ACTION',
        percentComplete: 0,
        createdAt: secs(rowTime),
        updatedAt: secs(rowTime),
        sortOrder: 0,
      ),
    ];
    final expectedNewTodosData = <v27.TodosData>[
      v27.TodosData(
        id: 1,
        calendarId: 1,
        summary: 'Buy milk',
        dueDate: secs(dueDate),
        priority: 3,
        status: 'NEEDS-ACTION',
        percentComplete: 0,
        createdAt: secs(rowTime),
        updatedAt: secs(rowTime),
        sortOrder: 0,
        syncId: null,
        icsUid: null,
        serverRev: 0,
        recurrenceRevision: 0,
      ),
    ];

    final oldTagsData = <v8.TagsData>[];
    final expectedNewTagsData = <v27.TagsData>[];

    final oldEventTagsData = <v8.EventTagsData>[];
    final expectedNewEventTagsData = <v27.EventTagsData>[];

    final oldTodoTagsData = <v8.TodoTagsData>[];
    final expectedNewTodoTagsData = <v27.TodoTagsData>[];

    final oldAttachmentsData = <v8.AttachmentsData>[];
    final expectedNewAttachmentsData = <v27.AttachmentsData>[];

    final oldRemindersData = <v8.RemindersData>[];
    final expectedNewRemindersData = <v27.RemindersData>[];

    await verifier.testWithDataIntegrity(
      oldVersion: 8,
      newVersion: 27,
      createOld: v8.DatabaseAtV8.new,
      createNew: v27.DatabaseAtV27.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insertAll(oldDb.calendars, oldCalendarsData);
        batch.insertAll(oldDb.events, oldEventsData);
        batch.insertAll(oldDb.todos, oldTodosData);
        batch.insertAll(oldDb.tags, oldTagsData);
        batch.insertAll(oldDb.eventTags, oldEventTagsData);
        batch.insertAll(oldDb.todoTags, oldTodoTagsData);
        batch.insertAll(oldDb.attachments, oldAttachmentsData);
        batch.insertAll(oldDb.reminders, oldRemindersData);
      },
      validateItems: (v27.DatabaseAtV27 newDb) async {
        expect(
          expectedNewCalendarsData,
          await newDb.select(newDb.calendars).get(),
        );
        expect(expectedNewEventsData, await newDb.select(newDb.events).get());
        final migratedTodos = await newDb.select(newDb.todos).get();
        expect(migratedTodos, hasLength(expectedNewTodosData.length));
        for (var i = 0; i < migratedTodos.length; i++) {
          expect(migratedTodos[i].summary, expectedNewTodosData[i].summary);
          expect(migratedTodos[i].dueDate, expectedNewTodosData[i].dueDate);
          expect(migratedTodos[i].rrule == null, isTrue);
          expect(migratedTodos[i].recurrenceLegacyState == null, isTrue);
        }
        expect(expectedNewTagsData, await newDb.select(newDb.tags).get());
        expect(
          expectedNewEventTagsData,
          await newDb.select(newDb.eventTags).get(),
        );
        expect(
          expectedNewTodoTagsData,
          await newDb.select(newDb.todoTags).get(),
        );
        expect(
          expectedNewAttachmentsData,
          await newDb.select(newDb.attachments).get(),
        );
        expect(
          expectedNewRemindersData,
          await newDb.select(newDb.reminders).get(),
        );
        expect(await newDb.select(newDb.syncOutbox).get(), isEmpty);
      },
    );
  });

  test(
    'real v9 to v27 migration preserves records, indexes and FK behavior',
    () async {
      final now = DateTime.utc(2026, 10, 4, 12).millisecondsSinceEpoch ~/ 1000;
      final trigger = now + 3600;
      await verifier.testWithDataIntegrity(
        oldVersion: 9,
        newVersion: 27,
        createOld: v9.DatabaseAtV9.new,
        createNew: v27.DatabaseAtV27.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insert(
            oldDb.calendars,
            v9.CalendarsCompanion.insert(
              name: 'Work',
              color: const Value('#123456'),
              timezone: const Value('Asia/Hong_Kong'),
              isActive: const Value(0),
              sortOrder: const Value(7),
            ),
          );
          batch.insert(
            oldDb.events,
            v9.EventsCompanion.insert(
              calendarId: 1,
              summary: 'v9 event',
              startDt: now,
              endDt: now + 3600,
              isAllDay: const Value(1),
              description: const Value('Event description'),
              location: const Value('Office'),
              rrule: const Value('FREQ=WEEKLY'),
              deletedAt: const Value(12345),
              createdAt: Value(now - 100),
              updatedAt: Value(now - 50),
              syncId: const Value('event-sync-id'),
              serverRev: const Value(8),
            ),
          );
          batch.insert(
            oldDb.todos,
            v9.TodosCompanion.insert(
              calendarId: 1,
              summary: 'v9 todo',
              dueDate: Value(now + 86400),
              startDate: Value(now - 3600),
              priority: const Value(3),
              status: const Value('NEEDS-ACTION'),
              description: const Value('Keep this field'),
              rrule: const Value('FREQ=MONTHLY'),
              completedAt: const Value(23456),
              percentComplete: const Value(25),
              createdAt: Value(now - 200),
              updatedAt: Value(now - 100),
              deletedAt: const Value(34567),
              sortOrder: const Value(12),
              parentId: const Value(9),
              syncId: const Value('todo-sync-id'),
              serverRev: const Value(9),
            ),
          );
          batch.insert(
            oldDb.tags,
            v9.TagsCompanion.insert(
              name: 'preserved',
              color: const Value('#654321'),
            ),
          );
          batch.insert(
            oldDb.eventTags,
            const v9.EventTagsCompanion(eventId: Value(1), tagId: Value(1)),
          );
          batch.insert(
            oldDb.todoTags,
            const v9.TodoTagsCompanion(todoId: Value(1), tagId: Value(1)),
          );
          batch.insert(
            oldDb.attachments,
            v9.AttachmentsCompanion.insert(
              parentType: 'todo',
              parentId: 1,
              filePath: '/data/keep.txt',
              fileName: 'keep.txt',
              fileSize: const Value(123),
              mimeType: const Value('text/plain'),
              createdAt: Value(now - 300),
            ),
          );
          batch.insert(
            oldDb.reminders,
            v9.RemindersCompanion.insert(
              parentType: 'todo',
              parentId: 1,
              triggerTime: trigger,
              isTriggered: const Value(1),
            ),
          );
        },
        validateItems: (v27.DatabaseAtV27 newDb) async {
          expect(newDb.schemaVersion, 27);
          final calendars = await newDb.select(newDb.calendars).get();
          final events = await newDb.select(newDb.events).get();
          final todos = await newDb.select(newDb.todos).get();
          final reminders = await newDb.select(newDb.reminders).get();
          expect(
            calendars.single,
            const v27.CalendarsData(
              id: 1,
              name: 'Work',
              color: '#123456',
              timezone: 'Asia/Hong_Kong',
              isActive: 0,
              sortOrder: 7,
              isDefault: 1,
              syncId: null,
              serverRev: 0,
            ),
          );
          expect(
            events.single,
            v27.EventsData(
              id: 1,
              calendarId: 1,
              summary: 'v9 event',
              startDt: now,
              endDt: now + 3600,
              isAllDay: 1,
              description: 'Event description',
              location: 'Office',
              rrule: 'FREQ=WEEKLY',
              deletedAt: 12345,
              createdAt: now - 100,
              updatedAt: now - 50,
              syncId: 'event-sync-id',
              serverRev: 8,
            ),
          );
          expect(
            todos.single,
            v27.TodosData(
              id: 1,
              calendarId: 1,
              summary: 'v9 todo',
              dueDate: now + 86400,
              startDate: now - 3600,
              priority: 3,
              status: 'NEEDS-ACTION',
              description: 'Keep this field',
              rrule: 'FREQ=MONTHLY',
              completedAt: 23456,
              percentComplete: 25,
              createdAt: now - 200,
              updatedAt: now - 100,
              deletedAt: 34567,
              sortOrder: 12,
              parentId: 9,
              syncId: 'todo-sync-id',
              serverRev: 9,
              recurrenceAnchorSource: null,
              recurrenceValueType: null,
              recurrenceAnchorValue: null,
              recurrenceTimeZone: null,
              recurrenceRule: null,
              recurrenceLegacyState: 'unknownLegacy',
              recurrenceRevision: 0,
              spaceId: 'personal',
              createdBy: 'human',
              lastModifiedBy: 'human',
            ),
          );
          expect(
            reminders.single,
            // v20 backfills the explicit rule from the pair that already
            // existed: the todo was due a day after the trigger.
            v27.RemindersData(
              id: 1,
              parentType: 'todo',
              parentId: 1,
              triggerTime: trigger,
              offsetSeconds: 86400 - 3600,
              isTriggered: 1,
              serverRev: 0,
            ),
          );
          expect(
            (await newDb.select(newDb.tags).get()).single,
            const v27.TagsData(
              id: 1,
              name: 'preserved',
              color: '#654321',
              serverRev: 0,
            ),
          );
          expect(await newDb.select(newDb.eventTags).get(), hasLength(1));
          expect(await newDb.select(newDb.todoTags).get(), hasLength(1));
          expect(await newDb.select(newDb.attachments).get(), [
            v27.AttachmentsData(
              id: 1,
              parentType: 'todo',
              parentId: 1,
              filePath: '/data/keep.txt',
              fileName: 'keep.txt',
              fileSize: 123,
              mimeType: 'text/plain',
              createdAt: now - 300,
              serverRev: 0,
            ),
          ]);
          expect(await newDb.select(newDb.taskAllocations).get(), isEmpty);
          final indexes = await newDb
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type='index' AND name LIKE 'task_allocations_%'",
              )
              .get();
          expect(indexes.map((row) => row.read<String>('name')).toSet(), {
            'task_allocations_todo_id',
            'task_allocations_todo_sync_id',
            'task_allocations_sync_id',
            'task_allocations_time_range',
          });
          final todoId = todos.single.id;
          await newDb.customStatement('PRAGMA foreign_keys = ON');
          final foreignKeys = await newDb
              .customSelect('PRAGMA foreign_key_list(task_allocations)')
              .get();
          expect(foreignKeys, hasLength(1));
          expect(foreignKeys.single.read<String>('table'), 'todos');
          expect(foreignKeys.single.read<String>('on_delete'), 'CASCADE');
          await (newDb.delete(
            newDb.todoTags,
          )..where((row) => row.todoId.equals(todoId))).go();
          final allocationId = await newDb
              .into(newDb.taskAllocations)
              .insert(
                v27.TaskAllocationsCompanion.insert(
                  todoId: Value(todoId),
                  startAt: DateTime.utc(2026, 10, 5, 9).millisecondsSinceEpoch,
                  endAt: DateTime.utc(2026, 10, 5, 10).millisecondsSinceEpoch,
                ),
              );
          await (newDb.delete(
            newDb.todos,
          )..where((row) => row.id.equals(todoId))).go();
          expect(
            await (newDb.select(
              newDb.taskAllocations,
            )..where((row) => row.id.equals(allocationId))).get(),
            isEmpty,
          );
        },
      );
    },
  );

  test(
    'v10 to v27 preserves allocations and permits unresolved parents',
    () async {
      final now = DateTime.utc(2026, 10, 4, 12).millisecondsSinceEpoch ~/ 1000;
      await verifier.testWithDataIntegrity(
        oldVersion: 10,
        newVersion: 27,
        createOld: v10.DatabaseAtV10.new,
        createNew: v27.DatabaseAtV27.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insert(
            oldDb.calendars,
            v10.CalendarsCompanion.insert(name: 'Personal'),
          );
          batch.insert(
            oldDb.todos,
            v10.TodosCompanion.insert(calendarId: 1, summary: 'Preserved Todo'),
          );
          batch.insert(
            oldDb.taskAllocations,
            v10.TaskAllocationsCompanion.insert(
              todoId: 1,
              startAt: now + 3600,
              endAt: now + 7200,
              state: const Value('cancelledByUser'),
              createdAt: Value(now - 20),
              updatedAt: Value(now - 10),
            ),
          );
        },
        validateItems: (v27.DatabaseAtV27 newDb) async {
          expect(newDb.schemaVersion, 27);
          final migrated = await newDb.select(newDb.taskAllocations).get();
          expect(migrated, hasLength(1));
          expect(migrated.single.todoId, 1);
          expect(migrated.single.todoSyncId, equals(null));
          expect(migrated.single.syncId, equals(null));
          expect(migrated.single.state, 'cancelledByUser');
          final unresolvedId = await newDb
              .into(newDb.taskAllocations)
              .insert(
                v27.TaskAllocationsCompanion.insert(
                  todoId: const Value(null),
                  todoSyncId: const Value('todo-from-another-device'),
                  startAt: DateTime.utc(2026, 10, 5, 9).millisecondsSinceEpoch,
                  endAt: DateTime.utc(2026, 10, 5, 10).millisecondsSinceEpoch,
                ),
              );
          final unresolved = await (newDb.select(
            newDb.taskAllocations,
          )..where((row) => row.id.equals(unresolvedId))).getSingle();
          expect(unresolved.todoId, equals(null));
          expect(unresolved.todoSyncId, 'todo-from-another-device');
        },
      );
    },
  );

  test('v20 to v27 adds effort_minutes and preserves to-do rows', () async {
    final created = DateTime.utc(2026, 12, 1, 8);
    final due = DateTime.utc(2026, 12, 2, 9);
    int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;
    await verifier.testWithDataIntegrity(
      oldVersion: 20,
      newVersion: 27,
      createOld: v20.DatabaseAtV20.new,
      createNew: v27.DatabaseAtV27.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insert(
          oldDb.calendars,
          v20.CalendarsCompanion.insert(name: 'Personal'),
        );
        batch.insert(
          oldDb.todos,
          v20.TodosCompanion.insert(
            calendarId: 1,
            summary: 'Keep me across v21',
            dueDate: Value(secs(due)),
            priority: const Value(2),
            description: const Value('notes'),
            createdAt: Value(secs(created)),
            updatedAt: Value(secs(created)),
          ),
        );
      },
      validateItems: (v27.DatabaseAtV27 newDb) async {
        expect(newDb.schemaVersion, 27);
        final todos = await newDb.select(newDb.todos).get();
        expect(todos, hasLength(1));
        final todo = todos.single;
        expect(todo.summary, 'Keep me across v21');
        expect(todo.dueDate, secs(due));
        expect(todo.priority, 2);
        expect(todo.description, 'notes');
        expect(todo.createdAt, secs(created));
        expect(todo.updatedAt, secs(created));
        expect(todo.effortMinutes, equals(null));
      },
    );
  });

  test('v21 to v27 adds system_calendar_links and preserves records', () async {
    final created = DateTime.utc(2026, 12, 1, 8);
    final due = DateTime.utc(2026, 12, 2, 9);
    int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;
    await verifier.testWithDataIntegrity(
      oldVersion: 21,
      newVersion: 27,
      createOld: v21.DatabaseAtV21.new,
      createNew: v27.DatabaseAtV27.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insert(
          oldDb.todos,
          v21.TodosCompanion.insert(
            calendarId: 1,
            summary: 'Keep me across v22',
            dueDate: Value(secs(due)),
            createdAt: Value(secs(created)),
            updatedAt: Value(secs(created)),
          ),
        );
      },
      validateItems: (v27.DatabaseAtV27 newDb) async {
        expect(newDb.schemaVersion, 27);
        final todos = await newDb.select(newDb.todos).get();
        expect(todos, hasLength(1));
        expect(todos.single.summary, 'Keep me across v22');
        // The new mapping table starts empty and accepts a local-only row.
        expect(await newDb.select(newDb.systemCalendarLinks).get(), isEmpty);
        await newDb.into(newDb.systemCalendarLinks).insert(
          v27.SystemCalendarLinksCompanion.insert(
            entityType: 'event',
            entityId: 7,
            systemCalendarId: 'cal-1',
            systemEventId: 'evt-1',
            snapshotStartMs: secs(created) * 1000,
            snapshotEndMs: secs(due) * 1000,
            lastSyncedAt: secs(created) * 1000,
          ),
        );
        final links = await newDb.select(newDb.systemCalendarLinks).get();
        expect(links, hasLength(1));
        expect(links.single.systemEventId, 'evt-1');
        expect(links.single.occurrenceStartMs, 0);
      },
    );
  });

  test('v22 to v27 adds todo_templates and preserves records', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    final due = DateTime.utc(2026, 12, 21, 9);
    int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;
    await verifier.testWithDataIntegrity(
      oldVersion: 22,
      newVersion: 27,
      createOld: v22.DatabaseAtV22.new,
      createNew: v27.DatabaseAtV27.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insert(
          oldDb.calendars,
          v22.CalendarsCompanion.insert(name: 'Personal'),
        );
        batch.insert(
          oldDb.todos,
          v22.TodosCompanion.insert(
            calendarId: 1,
            summary: 'Keep me across v24',
            dueDate: Value(secs(due)),
            createdAt: Value(secs(created)),
            updatedAt: Value(secs(created)),
          ),
        );
      },
      validateItems: (v27.DatabaseAtV27 newDb) async {
        expect(newDb.schemaVersion, 27);
        final todos = await newDb.select(newDb.todos).get();
        expect(todos, hasLength(1));
        expect(todos.single.summary, 'Keep me across v24');
        expect(todos.single.dueDate, secs(due));
        // The new table starts empty and accepts a local-only template row.
        expect(await newDb.select(newDb.todoTemplates).get(), isEmpty);
        await newDb.into(newDb.todoTemplates).insert(
          v27.TodoTemplatesCompanion.insert(title: 'Weekly review'),
        );
        final templates = await newDb.select(newDb.todoTemplates).get();
        expect(templates, hasLength(1));
        expect(templates.single.title, 'Weekly review');
        expect(templates.single.notes, equals(null));
        expect(templates.single.priority, 0);
        expect(templates.single.effortMinutes, equals(null));
        expect(templates.single.calendarId, equals(null));
        expect(templates.single.tagsJson, '[]');
        expect(templates.single.subtasksJson, '[]');
        expect(templates.single.deletedAt, equals(null));
      },
    );
  });

  test('v25 to v27 adds ai_autonomy columns and preserves to-do rows', () async {
    final created = DateTime.utc(2026, 12, 26, 8);
    final due = DateTime.utc(2026, 12, 27, 9);
    int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;
    await verifier.testWithDataIntegrity(
      oldVersion: 25,
      newVersion: 27,
      createOld: v25.DatabaseAtV25.new,
      createNew: v27.DatabaseAtV27.new,
      openTestedDatabase: AppDatabase.new,
      createItems: (batch, oldDb) {
        batch.insert(
          oldDb.calendars,
          v25.CalendarsCompanion.insert(name: 'Personal'),
        );
        batch.insert(
          oldDb.todos,
          v25.TodosCompanion.insert(
            calendarId: 1,
            summary: 'Keep me across v26',
            dueDate: Value(secs(due)),
            priority: const Value(1),
            description: const Value('notes'),
            effortMinutes: const Value(45),
            createdAt: Value(secs(created)),
            updatedAt: Value(secs(created)),
          ),
        );
      },
      validateItems: (v27.DatabaseAtV27 newDb) async {
        expect(newDb.schemaVersion, 27);
        final todos = await newDb.select(newDb.todos).get();
        expect(todos, hasLength(1));
        final todo = todos.single;
        expect(todo.summary, 'Keep me across v26');
        expect(todo.dueDate, secs(due));
        expect(todo.priority, 1);
        expect(todo.description, 'notes');
        expect(todo.effortMinutes, 45);
        expect(todo.createdAt, secs(created));
        expect(todo.updatedAt, secs(created));
        // Old rows stay unjudged; nothing guesses a judgement.
        expect(todo.aiAutonomy, equals(null));
        expect(todo.aiAutonomyReason, equals(null));
        // The new columns accept a judged row.
        await (newDb.update(newDb.todos)..where((t) => t.id.equals(todo.id)))
            .write(
              const v27.TodosCompanion(
                aiAutonomy: Value('autonomous'),
                aiAutonomyReason: Value('local tests only'),
              ),
            );
        final judged = await newDb.select(newDb.todos).getSingle();
        expect(judged.aiAutonomy, 'autonomous');
        expect(judged.aiAutonomyReason, 'local tests only');
      },
    );
  });

  test(
    'v26 to v27 adds todo lease columns and agent_runs table with indexes',
    () async {
      final created = DateTime.utc(2026, 12, 26, 8);
      final due = DateTime.utc(2026, 12, 27, 9);
      final started = DateTime.utc(2027, 1, 2, 0);
      final expires = DateTime.utc(2027, 1, 2, 0, 15);
      int secs(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;
      await verifier.testWithDataIntegrity(
        oldVersion: 26,
        newVersion: 27,
        createOld: v26.DatabaseAtV26.new,
        createNew: v27.DatabaseAtV27.new,
        openTestedDatabase: AppDatabase.new,
        createItems: (batch, oldDb) {
          batch.insert(
            oldDb.calendars,
            v26.CalendarsCompanion.insert(name: 'Personal'),
          );
          batch.insert(
            oldDb.todos,
            v26.TodosCompanion.insert(
              calendarId: 1,
              summary: 'Keep me across v27',
              dueDate: Value(secs(due)),
              priority: const Value(2),
              effortMinutes: const Value(30),
              aiAutonomy: const Value('autonomous'),
              aiAutonomyReason: const Value('local tests'),
              syncId: const Value('todo-v26-sync'),
              createdAt: Value(secs(created)),
              updatedAt: Value(secs(created)),
            ),
          );
        },
        validateItems: (v27.DatabaseAtV27 newDb) async {
          expect(newDb.schemaVersion, 27);
          final todo = (await newDb.select(newDb.todos).get()).single;
          expect(todo.summary, 'Keep me across v27');
          expect(todo.dueDate, secs(due));
          expect(todo.effortMinutes, 30);
          expect(todo.aiAutonomy, 'autonomous');
          expect(todo.aiAutonomyReason, 'local tests');
          expect(todo.syncId, 'todo-v26-sync');
          // Old rows remain unclaimed.
          expect(todo.claimedByAgent, equals(null));
          expect(todo.claimedByModel, equals(null));
          expect(todo.claimToken, equals(null));
          expect(todo.claimedAt, equals(null));
          expect(todo.claimExpiresAt, equals(null));

          final indexes = await newDb
              .customSelect(
                "SELECT name FROM sqlite_master WHERE type='index' "
                "AND name LIKE 'agent_runs_%'",
              )
              .get();
          expect(indexes.map((row) => row.read<String>('name')).toSet(), {
            'agent_runs_todo_sync_id',
            'agent_runs_status_started_at',
            'agent_runs_agent_model',
          });

          // New table accepts a run row and enforces unique sync_id.
          await newDb
              .into(newDb.agentRuns)
              .insert(
                v27.AgentRunsCompanion.insert(
                  syncId: 'run-1',
                  todoSyncId: 'todo-v26-sync',
                  todoId: Value(todo.id),
                  claimToken: 'tok-1',
                  agentName: 'codex',
                  modelId: const Value('deepseek-slow'),
                  status: 'running',
                  startedAt: secs(started),
                  leaseExpiresAt: secs(expires),
                  updatedAt: secs(started),
                ),
              );
          final runs = await newDb.select(newDb.agentRuns).get();
          expect(runs, hasLength(1));
          expect(runs.single.spaceId, 'personal');
          expect(runs.single.tagsJson, '[]');
          expect(runs.single.serverRev, 0);
        },
      );
    },
  );

  test('opening a v28 database fails closed with DatabaseDowngradeException',
      () async {
    final dbFile = await _createTempV28File();
    try {
      final tested = AppDatabase.forTesting(NativeDatabase(dbFile));
      await expectLater(
        tested.select(tested.todos).get(),
        throwsA(isA<DatabaseDowngradeException>()),
      );
      await tested.close();
      final check = raw_sql.sqlite3.open(dbFile.path);
      try {
        expect(check.userVersion, 28);
      } finally {
        check.dispose();
      }
    } finally {
      if (dbFile.parent.existsSync()) dbFile.parent.deleteSync(recursive: true);
    }
  });
}

Future<File> _createTempV28File() async {
  final dir = await Directory.systemTemp.createTemp('dayspark_v28_');
  final file = File('${dir.path}/test.db');
  final db = AppDatabase.forTesting(NativeDatabase(file));
  await db.select(db.calendars).get();
  await db.close();
  final raw = raw_sql.sqlite3.open(file.path);
  try {
    raw.execute('PRAGMA user_version = 28');
  } finally {
    raw.dispose();
  }
  return file;
}
