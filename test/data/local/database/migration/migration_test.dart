import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value, Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'package:dayspark/data/local/database/app_database.dart';

/// Helper: converts a [DateTime] to Unix seconds (Drift's default storage).
int _ts(DateTime dt) => dt.millisecondsSinceEpoch ~/ 1000;

/// Creates a temporary file with a v1-schema SQLite database seeded with
/// realistic data, then returns the [File]. The caller must delete the file.
File _createV1Database() {
  final file = File(
    '${Directory.systemTemp.path}/test_migrate_${DateTime.now().microsecondsSinceEpoch}.db',
  );
  final raw = sqlite3.open(file.path);

  // v1 schema: 8 tables (accounts did NOT exist, sync_queue did)

  // Calendars — NO account_id
  raw.execute('''
    CREATE TABLE calendars (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      caldav_href TEXT NOT NULL,
      name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#2563EB',
      timezone TEXT NOT NULL DEFAULT 'UTC',
      sync_token TEXT,
      etag TEXT,
      last_synced_at INTEGER,
      is_active INTEGER NOT NULL DEFAULT 1,
      sort_order INTEGER NOT NULL DEFAULT 0
    )
  ''');

  // Events — NO deleted_at
  raw.execute('''
    CREATE TABLE events (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL REFERENCES calendars(id),
      uid TEXT NOT NULL,
      summary TEXT NOT NULL,
      start_dt INTEGER NOT NULL,
      end_dt INTEGER NOT NULL,
      is_all_day INTEGER NOT NULL DEFAULT 0,
      description TEXT,
      location TEXT,
      rrule TEXT,
      etag TEXT,
      is_dirty INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
      updated_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
    )
  ''');

  // Todos — NO deleted_at, sort_order, parent_id
  raw.execute('''
    CREATE TABLE todos (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL REFERENCES calendars(id),
      uid TEXT NOT NULL,
      summary TEXT NOT NULL,
      due_date INTEGER,
      start_date INTEGER,
      priority INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'NEEDS-ACTION',
      description TEXT,
      rrule TEXT,
      completed_at INTEGER,
      percent_complete INTEGER NOT NULL DEFAULT 0,
      etag TEXT,
      is_dirty INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s','now')),
      updated_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
    )
  ''');

  // Tags
  raw.execute('''
    CREATE TABLE tags (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#6B7280'
    )
  ''');

  // EventTags
  raw.execute('''
    CREATE TABLE event_tags (
      event_id INTEGER NOT NULL REFERENCES events(id),
      tag_id INTEGER NOT NULL REFERENCES tags(id),
      PRIMARY KEY (event_id, tag_id)
    )
  ''');

  // TodoTags
  raw.execute('''
    CREATE TABLE todo_tags (
      todo_id INTEGER NOT NULL REFERENCES todos(id),
      tag_id INTEGER NOT NULL REFERENCES tags(id),
      PRIMARY KEY (todo_id, tag_id)
    )
  ''');

  // Attachments
  raw.execute('''
    CREATE TABLE attachments (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      parent_type TEXT NOT NULL,
      parent_id INTEGER NOT NULL,
      file_path TEXT NOT NULL,
      file_name TEXT NOT NULL,
      file_size INTEGER NOT NULL DEFAULT 0,
      mime_type TEXT,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
    )
  ''');

  // Reminders
  raw.execute('''
    CREATE TABLE reminders (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      parent_type TEXT NOT NULL,
      parent_id INTEGER NOT NULL,
      trigger_time INTEGER NOT NULL,
      is_triggered INTEGER NOT NULL DEFAULT 0
    )
  ''');

  // sync_queue (existed at v1, dropped in v5)
  raw.execute('''
    CREATE TABLE sync_queue (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      action TEXT NOT NULL,
      table_name TEXT NOT NULL,
      row_id INTEGER NOT NULL,
      payload TEXT,
      created_at INTEGER NOT NULL DEFAULT (strftime('%s','now'))
    )
  ''');

  // Seed realistic data using Unix seconds (Drift default storage)
  final now = _ts(DateTime.now());
  final eventStart = _ts(DateTime(2026, 5, 1, 10));
  final eventEnd = _ts(DateTime(2026, 5, 1, 11));
  final reminderTime = _ts(DateTime(2026, 5, 1, 9, 45));

  raw.execute(
    "INSERT INTO calendars (caldav_href, name) VALUES ('local://default', 'Personal')",
  );

  raw.execute(
    'INSERT INTO events (calendar_id, uid, summary, start_dt, end_dt, created_at, updated_at) '
    "VALUES (1, 'evt-001', 'Meeting', $eventStart, $eventEnd, $now, $now)",
  );

  raw.execute(
    'INSERT INTO todos (calendar_id, uid, summary, created_at, updated_at) '
    "VALUES (1, 'td-001', 'Buy milk', $now, $now)",
  );

  raw.execute("INSERT INTO tags (name) VALUES ('urgent')");

  raw.execute('INSERT INTO event_tags (event_id, tag_id) VALUES (1, 1)');
  raw.execute('INSERT INTO todo_tags (todo_id, tag_id) VALUES (1, 1)');

  raw.execute(
    'INSERT INTO reminders (parent_type, parent_id, trigger_time) '
    "VALUES ('event', 1, $reminderTime)",
  );

  raw.execute(
    'INSERT INTO attachments (parent_type, parent_id, file_path, file_name, created_at) '
    "VALUES ('todo', 1, '/tmp/receipt.pdf', 'receipt.pdf', $now)",
  );

  raw.execute(
    'INSERT INTO sync_queue (action, table_name, row_id, payload, created_at) '
    "VALUES ('create', 'todos', 1, '{\"uid\":\"td-001\"}', $now)",
  );

  // Set drift version to 1
  raw.execute('PRAGMA user_version = 1');
  raw.dispose();

  return file;
}

File _createV11Database() {
  final file = File(
    '${Directory.systemTemp.path}/test_migrate_v11_${DateTime.now().microsecondsSinceEpoch}.db',
  );
  final raw = sqlite3.open(file.path);
  raw.execute('''
    CREATE TABLE calendars (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#2563EB',
      timezone TEXT NOT NULL DEFAULT 'UTC',
      last_synced_at INTEGER,
      is_active INTEGER NOT NULL DEFAULT 1,
      sort_order INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute('''
    CREATE TABLE events (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL,
      summary TEXT NOT NULL,
      start_dt INTEGER NOT NULL,
      end_dt INTEGER NOT NULL,
      is_all_day INTEGER NOT NULL DEFAULT 0,
      description TEXT,
      location TEXT,
      rrule TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER,
      sync_id TEXT,
      server_rev INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute('''
    CREATE TABLE event_tags (
      event_id INTEGER NOT NULL REFERENCES events(id),
      tag_id INTEGER NOT NULL REFERENCES tags(id),
      PRIMARY KEY (event_id, tag_id)
    )
  ''');
  raw.execute('''
    CREATE TABLE todos (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL,
      summary TEXT NOT NULL,
      due_date INTEGER,
      start_date INTEGER,
      priority INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'NEEDS-ACTION',
      description TEXT,
      rrule TEXT,
      completed_at INTEGER,
      percent_complete INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER,
      sort_order INTEGER NOT NULL DEFAULT 0,
      parent_id INTEGER,
      sync_id TEXT,
      server_rev INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute(
    'CREATE TABLE tags (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL)',
  );
  raw.execute(
    'CREATE TABLE todo_tags (todo_id INTEGER NOT NULL, tag_id INTEGER NOT NULL, PRIMARY KEY(todo_id, tag_id))',
  );
  raw.execute(
    'CREATE TABLE attachments (id INTEGER NOT NULL PRIMARY KEY, parent_type TEXT NOT NULL, parent_id INTEGER NOT NULL, file_path TEXT NOT NULL, file_name TEXT NOT NULL, file_size INTEGER NOT NULL DEFAULT 0, mime_type TEXT, created_at INTEGER NOT NULL)',
  );
  raw.execute(
    'CREATE TABLE reminders (id INTEGER NOT NULL PRIMARY KEY, parent_type TEXT NOT NULL, parent_id INTEGER NOT NULL, trigger_time INTEGER NOT NULL, is_triggered INTEGER NOT NULL DEFAULT 0)',
  );
  raw.execute('''
    CREATE TABLE sync_outbox (
      op_id TEXT NOT NULL,
      record_id TEXT NOT NULL,
      type TEXT NOT NULL,
      op TEXT NOT NULL,
      payload_json TEXT NULL,
      base_rev INTEGER NULL,
      created_at INTEGER NOT NULL,
      PRIMARY KEY (op_id)
    )
  ''');
  raw.execute(
    'CREATE TABLE task_allocations (id INTEGER NOT NULL PRIMARY KEY, todo_id INTEGER, todo_sync_id TEXT, occurrence_id TEXT, start_at INTEGER NOT NULL, end_at INTEGER NOT NULL, state TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, sync_id TEXT, server_rev INTEGER NOT NULL DEFAULT 0)',
  );
  raw.execute(
    'CREATE INDEX task_allocations_todo_id ON task_allocations (todo_id)',
  );
  raw.execute(
    'CREATE INDEX task_allocations_todo_sync_id ON task_allocations (todo_sync_id)',
  );
  raw.execute(
    'CREATE INDEX task_allocations_sync_id ON task_allocations (sync_id)',
  );
  raw.execute(
    'CREATE INDEX task_allocations_time_range ON task_allocations (start_at, end_at)',
  );
  raw.execute("INSERT INTO calendars (id,name) VALUES (1,'Personal')");
  final now = _ts(DateTime.utc(2026, 10, 5));
  final date = _ts(DateTime.utc(2026, 10, 6, 9));
  final due = _ts(DateTime.utc(2026, 10, 7, 17));
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,created_at,updated_at) VALUES (1,1,'plain',$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,rrule,created_at,updated_at,sync_id) VALUES (2,1,'start only',$date,'FREQ=DAILY',$now,$now,'todo-sync-2')",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,due_date,rrule,created_at,updated_at) VALUES (3,1,'due only',$due,'FREQ=WEEKLY',$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,due_date,rrule,status,completed_at,created_at,updated_at) VALUES (4,1,'both completed',$date,$due,'FREQ=MONTHLY','COMPLETED',$now,$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,rrule,deleted_at,created_at,updated_at) VALUES (5,1,'trashed',$date,'FREQ=YEARLY',$now,$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,due_date,rrule,created_at,updated_at) VALUES (6,1,'allocation linked',$due,'FREQ=DAILY',$now,$now)",
  );
  raw.execute("INSERT INTO tags (id,name,color) VALUES (1,'keep','#123456')");
  raw.execute('INSERT INTO todo_tags (todo_id,tag_id) VALUES (2,1)');
  raw.execute(
    "INSERT INTO attachments (id,parent_type,parent_id,file_path,file_name,created_at) VALUES (1,'todo',2,'/tmp/a','a.pdf',$now)",
  );
  raw.execute(
    "INSERT INTO reminders (id,parent_type,parent_id,trigger_time) VALUES (1,'todo',2,$due)",
  );
  raw.execute(
    "INSERT INTO task_allocations (id,todo_id,todo_sync_id,start_at,end_at,state,created_at,updated_at) VALUES (1,6,'parent-sync',${date * 1000},${(date + 3600) * 1000},'active',$now,$now)",
  );
  raw.execute('PRAGMA user_version = 11');
  raw.dispose();
  return file;
}

/// Opens [file] with Drift at the current schemaVersion and verifies data.
Future<void> _runAndVerify(File file) async {
  final db = AppDatabase.forExecutor(NativeDatabase(file));

  try {
    // All 8 original tables: data survived
    expect((await (db.select(db.calendars)).get()).length, 1);
    expect((await (db.select(db.events)).get()).length, 1);
    expect((await (db.select(db.todos)).get()).length, 1);
    expect((await (db.select(db.tags)).get()).length, 1);
    expect((await (db.select(db.eventTags)).get()).length, 1);
    expect((await (db.select(db.todoTags)).get()).length, 1);
    expect((await (db.select(db.reminders)).get()).length, 1);
    expect((await (db.select(db.attachments)).get()).length, 1);

    Future<Set<String>> columnsOf(String table) async {
      final rows = await db.customSelect('PRAGMA table_info($table)').get();
      return rows.map((r) => r.data['name'] as String).toSet();
    }

    Future<bool> tableExists(String table) async {
      final row = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table' AND name = '$table'",
          )
          .getSingleOrNull();
      return row != null;
    }

    // v8: CalDAV sync columns dropped
    final calendarCols = await columnsOf('calendars');
    // v19: calendars carry a server revision so the entity can be pushed.
    // v20: reminders carry their explicit rule (offset_seconds).
    // v21: to-dos carry an optional effort estimate in minutes.
    expect(calendarCols, contains('server_rev'));
    expect(calendarCols, isNot(contains('caldav_href')));
    expect(calendarCols, isNot(contains('sync_token')));
    expect(calendarCols, isNot(contains('etag')));
    expect(calendarCols, isNot(contains('account_id')));
    expect(calendarCols, contains('name'));

    final eventCols = await columnsOf('events');
    expect(eventCols, isNot(contains('uid')));
    expect(eventCols, isNot(contains('etag')));
    expect(eventCols, isNot(contains('is_dirty')));
    expect(eventCols, contains('summary'));

    final todoCols = await columnsOf('todos');
    expect(todoCols, isNot(contains('uid')));
    expect(todoCols, isNot(contains('etag')));
    expect(todoCols, isNot(contains('is_dirty')));
    expect(todoCols, contains('summary'));
    expect(todoCols, contains('effort_minutes'));
    expect(todoCols, contains('space_id'));
    expect(todoCols, contains('created_by'));
    expect(todoCols, contains('last_modified_by'));
    final legacyTodo = await db.select(db.todos).getSingle();
    expect(legacyTodo.effortMinutes, isNull);
    expect(legacyTodo.spaceId, 'personal');
    expect(legacyTodo.createdBy, 'human');
    expect(legacyTodo.lastModifiedBy, 'human');
    // v24: built-in spaces exist on upgraded databases.
    expect(await tableExists('spaces'), true);
    final spaces = await db.select(db.spaces).get();
    expect(spaces.map((space) => space.slug), containsAll(['personal', 'shared']));

    // v25: local-only tabular import checkpoints table (P2-6).
    expect(await tableExists('import_checkpoints'), true);
    expect(await db.select(db.importCheckpoints).get(), isEmpty);

    // v26: AI autonomy judgement columns; legacy rows stay unjudged.
    expect(todoCols, contains('ai_autonomy'));
    expect(todoCols, contains('ai_autonomy_reason'));
    expect(legacyTodo.aiAutonomy, isNull);
    expect(legacyTodo.aiAutonomyReason, isNull);

    // v27: agent lease columns and agent_runs history table; legacy rows stay unclaimed.
    expect(
      todoCols,
      containsAll([
        'claimed_by_agent',
        'claimed_by_model',
        'claim_token',
        'claimed_at',
        'claim_expires_at',
      ]),
    );
    expect(legacyTodo.claimedByAgent, isNull);
    expect(legacyTodo.claimedByModel, isNull);
    expect(legacyTodo.claimToken, isNull);
    expect(legacyTodo.claimedAt, isNull);
    expect(legacyTodo.claimExpiresAt, isNull);
    expect(await tableExists('agent_runs'), true);
    expect(await db.select(db.agentRuns).get(), isEmpty);

    // v8: accounts table gone; v5: sync_queue gone
    expect(await tableExists('accounts'), false);
    expect(await tableExists('sync_queue'), false);
    expect(await tableExists('task_allocations'), true);
    expect(
      (await db
              .customSelect('SELECT COUNT(*) AS count FROM task_allocations')
              .getSingle())
          .data['count'],
      0,
    );
    final allocationCols = await columnsOf('task_allocations');
    expect(
      allocationCols,
      containsAll([
        'id',
        'todo_id',
        'start_at',
        'end_at',
        'state',
        'created_at',
        'updated_at',
        'created_by',
        'last_modified_by',
      ]),
    );

    // v9: sync columns exist with correct defaults
    final eventSyncCols = await columnsOf('events');
    expect(eventSyncCols, contains('sync_id'));
    expect(eventSyncCols, contains('server_rev'));
    final todoSyncCols = await columnsOf('todos');
    expect(todoSyncCols, contains('sync_id'));
    expect(todoSyncCols, contains('server_rev'));
    expect(await tableExists('sync_outbox'), true);

    // Columns added by v3/v4/v6/v7 migrations exist with correct defaults
    final todos = await (db.select(db.todos)).get();
    expect(todos.first.deletedAt, isNull); // v3: add deleted_at
    expect(todos.first.sortOrder, 0); // v4: add sort_order
    expect(todos.first.parentId, isNull); // v7: add parent_id
    expect(todos.first.syncId, isNull); // v9: never enqueued yet
    expect(todos.first.serverRev, 0); // v9: default rev

    final events = await (db.select(db.events)).get();
    expect(events.first.deletedAt, isNull); // v6: add deleted_at
    expect(events.first.syncId, isNull); // v9: never enqueued yet
    expect(events.first.serverRev, 0); // v9: default rev

    // Original data values intact on surviving columns
    final calendars = await (db.select(db.calendars)).get();
    expect(calendars.first.name, 'Personal');
    expect(events.first.summary, 'Meeting');
    expect(events.first.startDt, DateTime(2026, 5, 1, 10));
    expect(events.first.endDt, DateTime(2026, 5, 1, 11));
    expect(todos.first.summary, 'Buy milk');

    // New rows work with current schema
    final newCalId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Work'));
    expect(newCalId, greaterThan(0));

    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: newCalId,
            summary: 'New event',
            startDt: DateTime(2026, 6, 1),
            endDt: DateTime(2026, 6, 1),
          ),
        );

    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(calendarId: newCalId, summary: 'New todo'),
        );
  } finally {
    await db.close();
  }
}

/// Builds a physical schema at an older version with raw SQLite. The fixture
/// deliberately does not go through [AppDatabase]: constructing the environment
/// with the object under test would make the test self-certifying.
File _createLegacyDatabase(int version) {
  assert(version == 9 || version == 10 || version == 11);
  final file = File(
    '${Directory.systemTemp.path}/test_migrate_v${version}_${DateTime.now().microsecondsSinceEpoch}.db',
  );
  final raw = sqlite3.open(file.path);
  raw.execute('''
    CREATE TABLE calendars (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      color TEXT NOT NULL DEFAULT '#2563EB',
      timezone TEXT NOT NULL DEFAULT 'UTC',
      last_synced_at INTEGER,
      is_active INTEGER NOT NULL DEFAULT 1,
      sort_order INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute('''
    CREATE TABLE events (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL,
      summary TEXT NOT NULL,
      start_dt INTEGER NOT NULL,
      end_dt INTEGER NOT NULL,
      is_all_day INTEGER NOT NULL DEFAULT 0,
      description TEXT,
      location TEXT,
      rrule TEXT,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER,
      sync_id TEXT,
      server_rev INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute('''
    CREATE TABLE event_tags (
      event_id INTEGER NOT NULL REFERENCES events(id),
      tag_id INTEGER NOT NULL REFERENCES tags(id),
      PRIMARY KEY (event_id, tag_id)
    )
  ''');
  raw.execute('''
    CREATE TABLE todos (
      id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
      calendar_id INTEGER NOT NULL,
      summary TEXT NOT NULL,
      due_date INTEGER,
      start_date INTEGER,
      priority INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'NEEDS-ACTION',
      description TEXT,
      rrule TEXT,
      completed_at INTEGER,
      percent_complete INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL,
      updated_at INTEGER NOT NULL,
      deleted_at INTEGER,
      sort_order INTEGER NOT NULL DEFAULT 0,
      parent_id INTEGER,
      sync_id TEXT,
      server_rev INTEGER NOT NULL DEFAULT 0
    )
  ''');
  raw.execute(
    'CREATE TABLE tags (id INTEGER NOT NULL PRIMARY KEY, name TEXT NOT NULL, color TEXT NOT NULL)',
  );
  raw.execute(
    'CREATE TABLE todo_tags (todo_id INTEGER NOT NULL, tag_id INTEGER NOT NULL, PRIMARY KEY(todo_id, tag_id))',
  );
  raw.execute(
    'CREATE TABLE attachments (id INTEGER NOT NULL PRIMARY KEY, parent_type TEXT NOT NULL, parent_id INTEGER NOT NULL, file_path TEXT NOT NULL, file_name TEXT NOT NULL, file_size INTEGER NOT NULL DEFAULT 0, mime_type TEXT, created_at INTEGER NOT NULL)',
  );
  raw.execute(
    'CREATE TABLE reminders (id INTEGER NOT NULL PRIMARY KEY, parent_type TEXT NOT NULL, parent_id INTEGER NOT NULL, trigger_time INTEGER NOT NULL, is_triggered INTEGER NOT NULL DEFAULT 0)',
  );
  raw.execute(
    'CREATE TABLE sync_outbox (op_id TEXT NOT NULL PRIMARY KEY, record_id TEXT NOT NULL, type TEXT NOT NULL, op TEXT NOT NULL, payload_json TEXT, base_rev INTEGER, created_at INTEGER NOT NULL)',
  );
  if (version == 10) {
    raw.execute(
      'CREATE TABLE task_allocations (id INTEGER NOT NULL PRIMARY KEY, todo_id INTEGER, start_at INTEGER NOT NULL, end_at INTEGER NOT NULL, state TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_todo_id ON task_allocations (todo_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_time_range ON task_allocations (start_at, end_at)',
    );
  } else if (version == 11) {
    raw.execute(
      'CREATE TABLE task_allocations (id INTEGER NOT NULL PRIMARY KEY, todo_id INTEGER, todo_sync_id TEXT, occurrence_id TEXT, start_at INTEGER NOT NULL, end_at INTEGER NOT NULL, state TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, sync_id TEXT, server_rev INTEGER NOT NULL DEFAULT 0)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_todo_id ON task_allocations (todo_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_todo_sync_id ON task_allocations (todo_sync_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_sync_id ON task_allocations (sync_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_time_range ON task_allocations (start_at, end_at)',
    );
  }
  raw.execute("INSERT INTO calendars (id,name) VALUES (1,'Personal')");
  final now = _ts(DateTime.utc(2026, 10, 5));
  final date = _ts(DateTime.utc(2026, 10, 6, 9));
  final due = _ts(DateTime.utc(2026, 10, 7, 17));
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,created_at,updated_at) VALUES (1,1,'plain',$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,rrule,created_at,updated_at,sync_id) VALUES (2,1,'start only',$date,'FREQ=DAILY',$now,$now,'todo-sync-2')",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,due_date,rrule,created_at,updated_at) VALUES (3,1,'due only',$due,'FREQ=WEEKLY',$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,due_date,rrule,status,completed_at,created_at,updated_at) VALUES (4,1,'both completed',$date,$due,'FREQ=MONTHLY','COMPLETED',$now,$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,start_date,rrule,deleted_at,created_at,updated_at) VALUES (5,1,'trashed',$date,'FREQ=YEARLY',$now,$now,$now)",
  );
  raw.execute(
    "INSERT INTO todos (id,calendar_id,summary,due_date,rrule,created_at,updated_at) VALUES (6,1,'allocation linked',$due,'FREQ=DAILY',$now,$now)",
  );
  raw.execute("INSERT INTO tags (id,name,color) VALUES (1,'keep','#123456')");
  raw.execute('INSERT INTO todo_tags (todo_id,tag_id) VALUES (2,1)');
  raw.execute(
    "INSERT INTO attachments (id,parent_type,parent_id,file_path,file_name,created_at) VALUES (1,'todo',2,'/tmp/a','a.pdf',$now)",
  );
  raw.execute(
    "INSERT INTO reminders (id,parent_type,parent_id,trigger_time) VALUES (1,'todo',2,$due)",
  );
  if (version == 10) {
    raw.execute(
      "INSERT INTO task_allocations (id,todo_id,start_at,end_at,state,created_at,updated_at) VALUES (1,6,${date * 1000},${(date + 3600) * 1000},'active',$now,$now)",
    );
  } else if (version == 11) {
    raw.execute(
      "INSERT INTO task_allocations (id,todo_id,todo_sync_id,start_at,end_at,state,created_at,updated_at) VALUES (1,6,'parent-sync',${date * 1000},${(date + 3600) * 1000},'active',$now,$now)",
    );
  }
  raw.execute('PRAGMA user_version = $version');
  raw.dispose();
  return file;
}

/// Reproduces the file state left behind when a build without an atomic v11
/// rebuild was interrupted after renaming the old table: the authoritative
/// rows sit in `task_allocations_v10`. With [keepEmptyTarget] the interrupted
/// build had also recreated an empty target-shaped `task_allocations`; without
/// it the live table was never recreated.
File _createLeftoverAllocationsDatabase({
  required bool keepEmptyTarget,
  required int marker,
}) {
  final file = _createLegacyDatabase(10);
  final raw = sqlite3.open(file.path);
  try {
    raw.execute('DROP INDEX IF EXISTS task_allocations_todo_id');
    raw.execute('DROP INDEX IF EXISTS task_allocations_time_range');
    raw.execute('ALTER TABLE task_allocations RENAME TO task_allocations_v10');
    if (keepEmptyTarget) {
      raw.execute('''
        CREATE TABLE task_allocations (
          id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
          todo_id INTEGER NULL REFERENCES todos (id) ON DELETE CASCADE,
          todo_sync_id TEXT NULL,
          occurrence_id TEXT NULL,
          start_at INTEGER NOT NULL,
          end_at INTEGER NOT NULL,
          state TEXT NOT NULL DEFAULT 'active',
          created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
          updated_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
          sync_id TEXT NULL,
          server_rev INTEGER NOT NULL DEFAULT 0
        )
      ''');
    }
    raw.execute('PRAGMA user_version = $marker');
  } finally {
    raw.dispose();
  }
  return file;
}

/// Creates a physical v16 database with raw SQLite, mirroring the schema and
/// data shape of a real user database that a released v0.26.0 build later
/// opened: every v16 table, column and allocation index exists, while
/// `user_version` can be rewritten to 9 by that older build.
File _createV16Database() {
  final file = File(
    '${Directory.systemTemp.path}/test_migrate_v16_${DateTime.now().microsecondsSinceEpoch}.db',
  );
  final raw = sqlite3.open(file.path);
  try {
    raw.execute('''
      CREATE TABLE "calendars" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "name" TEXT NOT NULL,
        "color" TEXT NOT NULL DEFAULT '#2563EB',
        "timezone" TEXT NOT NULL DEFAULT 'UTC',
        "last_synced_at" INTEGER NULL,
        "is_active" INTEGER NOT NULL DEFAULT 1 CHECK ("is_active" IN (0, 1)),
        "sort_order" INTEGER NOT NULL DEFAULT 0,
        "sync_id" TEXT NULL
      )
    ''');
    raw.execute('''
      CREATE TABLE "events" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "calendar_id" INTEGER NOT NULL REFERENCES calendars (id),
        "summary" TEXT NOT NULL,
        "start_dt" INTEGER NOT NULL,
        "end_dt" INTEGER NOT NULL,
        "is_all_day" INTEGER NOT NULL DEFAULT 0 CHECK ("is_all_day" IN (0, 1)),
        "description" TEXT NULL,
        "location" TEXT NULL,
        "rrule" TEXT NULL,
        "deleted_at" INTEGER NULL,
        "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0,
        "ics_uid" TEXT NULL,
        "exdates" TEXT NULL
      )
    ''');
    raw.execute('''
      CREATE TABLE "todos" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "calendar_id" INTEGER NOT NULL REFERENCES calendars (id),
        "summary" TEXT NOT NULL,
        "due_date" INTEGER NULL,
        "start_date" INTEGER NULL,
        "priority" INTEGER NOT NULL DEFAULT 0,
        "status" TEXT NOT NULL DEFAULT 'NEEDS-ACTION',
        "description" TEXT NULL,
        "rrule" TEXT NULL,
        "completed_at" INTEGER NULL,
        "percent_complete" INTEGER NOT NULL DEFAULT 0,
        "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "deleted_at" INTEGER NULL,
        "sort_order" INTEGER NOT NULL DEFAULT 0,
        "parent_id" INTEGER NULL,
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0,
        "recurrence_anchor_source" TEXT NULL,
        "recurrence_value_type" TEXT NULL,
        "recurrence_anchor_value" TEXT NULL,
        "recurrence_time_zone" TEXT NULL,
        "recurrence_rule" TEXT NULL,
        "recurrence_legacy_state" TEXT NULL,
        "recurrence_revision" INTEGER NOT NULL DEFAULT 0,
        "recurrence_evidence" TEXT NULL,
        "ics_uid" TEXT NULL
      )
    ''');
    raw.execute('''
      CREATE TABLE "tags" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "name" TEXT NOT NULL,
        "color" TEXT NOT NULL DEFAULT '#6B7280',
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0
      )
    ''');
    raw.execute('''
      CREATE TABLE "event_tags" (
        "event_id" INTEGER NOT NULL REFERENCES events (id),
        "tag_id" INTEGER NOT NULL REFERENCES tags (id),
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY ("event_id", "tag_id")
      )
    ''');
    raw.execute('''
      CREATE TABLE "todo_tags" (
        "todo_id" INTEGER NOT NULL REFERENCES todos (id),
        "tag_id" INTEGER NOT NULL REFERENCES tags (id),
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY ("todo_id", "tag_id")
      )
    ''');
    raw.execute('''
      CREATE TABLE "attachments" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "parent_type" TEXT NOT NULL,
        "parent_id" INTEGER NOT NULL,
        "file_path" TEXT NOT NULL,
        "file_name" TEXT NOT NULL,
        "file_size" INTEGER NOT NULL DEFAULT 0,
        "mime_type" TEXT NULL,
        "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "sync_id" TEXT NULL,
        "parent_sync_id" TEXT NULL,
        "server_file_ref" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0
      )
    ''');
    raw.execute('''
      CREATE TABLE "reminders" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "parent_type" TEXT NOT NULL,
        "parent_id" INTEGER NOT NULL,
        "trigger_time" INTEGER NOT NULL,
        "is_triggered" INTEGER NOT NULL DEFAULT 0 CHECK ("is_triggered" IN (0, 1)),
        "sync_id" TEXT NULL,
        "parent_sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0
      )
    ''');
    raw.execute('''
      CREATE TABLE "sync_outbox" (
        "op_id" TEXT NOT NULL,
        "record_id" TEXT NOT NULL,
        "type" TEXT NOT NULL,
        "op" TEXT NOT NULL,
        "payload_json" TEXT NULL,
        "base_rev" INTEGER NULL,
        "created_at" INTEGER NOT NULL,
        PRIMARY KEY ("op_id")
      )
    ''');
    raw.execute('''
      CREATE TABLE "task_allocations" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "todo_id" INTEGER NULL REFERENCES todos (id) ON DELETE CASCADE,
        "todo_sync_id" TEXT NULL,
        "occurrence_id" TEXT NULL,
        "start_at" INTEGER NOT NULL,
        "end_at" INTEGER NOT NULL,
        "state" TEXT NOT NULL DEFAULT 'active',
        "created_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "sync_id" TEXT NULL,
        "server_rev" INTEGER NOT NULL DEFAULT 0
      )
    ''');
    raw.execute('''
      CREATE TABLE "task_instance_states" (
        "id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        "sync_id" TEXT NOT NULL UNIQUE,
        "todo_sync_id" TEXT NOT NULL,
        "todo_id" INTEGER NULL,
        "occurrence_id" TEXT NOT NULL,
        "status" TEXT NOT NULL DEFAULT 'completed',
        "completed_at" INTEGER NULL,
        "updated_at" INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
        "server_rev" INTEGER NOT NULL DEFAULT 0,
        UNIQUE ("todo_sync_id", "occurrence_id")
      )
    ''');
    raw.execute(
      'CREATE INDEX task_allocations_todo_id ON task_allocations (todo_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_todo_sync_id ON task_allocations (todo_sync_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_sync_id ON task_allocations (sync_id)',
    );
    raw.execute(
      'CREATE INDEX task_allocations_time_range ON task_allocations (start_at, end_at)',
    );

    final now = _ts(DateTime.utc(2026, 10, 5, 9));
    final eventStart = _ts(DateTime.utc(2026, 10, 6, 9));
    final due = _ts(DateTime.utc(2026, 10, 7, 17));
    raw.execute(
      'INSERT INTO calendars (id, name, color, timezone, sync_id) '
      "VALUES (1, 'Personal', '#2563EB', 'UTC', 'cal-sync-1')",
    );
    for (var id = 1; id <= 6; id++) {
      final dueDate = id == 4 ? 'NULL' : '$due';
      raw.execute(
        'INSERT INTO todos '
        '(id, calendar_id, summary, due_date, created_at, updated_at, sync_id) '
        "VALUES ($id, 1, 'todo $id', $dueDate, $now, $now, 'todo-sync-$id')",
      );
    }
    raw.execute('''
      UPDATE todos SET
        rrule = 'FREQ=WEEKLY;INTERVAL=1;BYDAY=TU',
        recurrence_anchor_source = 'due',
        recurrence_value_type = 'dateTime',
        recurrence_anchor_value = '2026-10-07T17:00:00',
        recurrence_time_zone = 'Asia/Hong_Kong',
        recurrence_rule = 'FREQ=WEEKLY;INTERVAL=1;BYDAY=TU',
        recurrence_legacy_state = 'knownZoned',
        recurrence_revision = 2
      WHERE id = 6
    ''');
    raw.execute(
      'INSERT INTO events '
      '(id, calendar_id, summary, start_dt, end_dt, created_at, updated_at, '
      'sync_id, server_rev, ics_uid, exdates) VALUES '
      "(1, 1, 'event 1', $eventStart, ${eventStart + 3600}, $now, $now, "
      "'event-sync-1', 2, 'uid-1', '2026-10-13T09:00:00Z')",
    );
    raw.execute(
      'INSERT INTO events '
      '(id, calendar_id, summary, start_dt, end_dt, created_at, updated_at, '
      'sync_id, server_rev) VALUES '
      "(2, 1, 'event 2', $eventStart, ${eventStart + 1800}, $now, $now, "
      "'event-sync-2', 0)",
    );
    raw.execute("INSERT INTO tags (id, name) VALUES (1, 'keep')");
    raw.execute('INSERT INTO todo_tags (todo_id, tag_id) VALUES (2, 1)');
    raw.execute(
      'INSERT INTO attachments '
      '(id, parent_type, parent_id, file_path, file_name, created_at) '
      "VALUES (1, 'todo', 2, '/tmp/a', 'a.pdf', $now)",
    );
    raw.execute(
      'INSERT INTO sync_outbox '
      '(op_id, record_id, type, op, payload_json, created_at) '
      "VALUES ('op-1', 'todo-sync-6', 'todo', 'upsert', '{}', $now)",
    );
    raw.execute(
      'INSERT INTO reminders '
      '(id, parent_type, parent_id, trigger_time, sync_id, parent_sync_id) '
      "VALUES (1, 'todo', 2, ${due - 3600}, 'rem-sync-1', 'todo-sync-2')",
    );
    raw.execute(
      'INSERT INTO reminders '
      '(id, parent_type, parent_id, trigger_time, sync_id, parent_sync_id) '
      "VALUES (2, 'event', 1, ${eventStart - 900}, 'rem-sync-2', 'event-sync-1')",
    );
    raw.execute(
      'INSERT INTO reminders (id, parent_type, parent_id, trigger_time) '
      "VALUES (3, 'todo', 999, $now)",
    );
    raw.execute(
      'INSERT INTO task_allocations '
      '(id, todo_id, todo_sync_id, occurrence_id, start_at, end_at, state, '
      'created_at, updated_at, sync_id, server_rev) VALUES '
      "(1, 2, 'todo-sync-2', NULL, ${eventStart * 1000}, ${(eventStart + 3600) * 1000}, 'active', $now, $now, 'alloc-sync-1', 2), "
      "(2, 5, 'todo-sync-5', NULL, ${(eventStart + 3600) * 1000}, ${(eventStart + 7200) * 1000}, 'active', $now, $now, 'alloc-sync-2', 0), "
      "(3, 6, 'todo-sync-6', 'v1:DT:2026-10-12T09:00:00@Asia/Hong_Kong', ${due * 1000}, ${(due + 3600) * 1000}, 'active', $now, $now, 'alloc-sync-3', 0)",
    );
    raw.execute(
      'INSERT INTO task_instance_states '
      '(id, sync_id, todo_sync_id, todo_id, occurrence_id, status, '
      'completed_at, updated_at, server_rev) VALUES '
      "(1, 'inst-sync-1', 'todo-sync-6', 6, 'v1:DT:2026-10-12T09:00:00@Asia/Hong_Kong', 'completed', $now, $now, 1)",
    );
    raw.execute('PRAGMA user_version = 16');
  } finally {
    raw.dispose();
  }
  return file;
}

int _userVersion(File file) {
  final raw = sqlite3.open(file.path);
  try {
    return raw.select('PRAGMA user_version').first.columnAt(0) as int;
  } finally {
    raw.dispose();
  }
}

void _setUserVersion(File file, int version) {
  final raw = sqlite3.open(file.path);
  try {
    raw.execute('PRAGMA user_version = $version');
  } finally {
    raw.dispose();
  }
}

/// Schema + row snapshot. `PRAGMA user_version` lives in the file header, not
/// in `sqlite_master`, so equal dumps mean "only the marker changed".
String _dump(File file) {
  final raw = sqlite3.open(file.path);
  try {
    final buffer = StringBuffer();
    final tables = raw.select(
      "SELECT name, sql FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    for (final table in tables) {
      buffer.writeln('table|${table['name']}|${table['sql']}');
    }
    final indexes = raw.select(
      "SELECT name, sql FROM sqlite_master WHERE type = 'index' "
      'AND sql IS NOT NULL ORDER BY name',
    );
    for (final index in indexes) {
      buffer.writeln('index|${index['name']}|${index['sql']}');
    }
    for (final table in tables) {
      final name = table['name'] as String;
      final rows = raw.select('SELECT * FROM "$name" ORDER BY rowid');
      for (final row in rows) {
        buffer.writeln('row|$name|${row.values}');
      }
    }
    return buffer.toString();
  } finally {
    raw.dispose();
  }
}

List<String> _allocationFingerprints(File file) {
  final raw = sqlite3.open(file.path);
  try {
    return [
      for (final row in raw.select(
        'SELECT id, todo_id, todo_sync_id, occurrence_id, sync_id, '
        'server_rev, state FROM task_allocations ORDER BY id',
      ))
        '${row['id']}|${row['todo_id']}|${row['todo_sync_id']}|'
            '${row['occurrence_id']}|${row['sync_id']}|${row['server_rev']}|'
            '${row['state']}',
    ];
  } finally {
    raw.dispose();
  }
}

Future<void> _openAndClose(File file) async {
  final db = AppDatabase.forExecutor(NativeDatabase(file));
  try {
    await db.customSelect('SELECT 1').get();
  } finally {
    await db.close();
  }
}

Future<bool> _tableExists(AppDatabase db, String table) async {
  final row = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        variables: [Variable.withString(table)],
      )
      .getSingleOrNull();
  return row != null;
}

Map<int, String> _todoSummaries(File file) {
  final raw = sqlite3.open(file.path);
  try {
    final rows = raw.select('SELECT id, summary FROM todos ORDER BY id');
    return {
      for (final row in rows) row['id'] as int: row['summary'] as String,
    };
  } finally {
    raw.dispose();
  }
}

/// Exercises the downgrade guard with a lower [schemaVersion] through this
/// build's own migration code. A released older binary does not contain this
/// guard, so the test proves the guard, not old-binary protection.
class _V9ProbeDatabase extends AppDatabase {
  _V9ProbeDatabase(super.executor);

  @override
  int get schemaVersion => 9;
}

void main() {
  group('Database migration', () {
    test('v1 → v26 full migration preserves data integrity', () async {
      final file = _createV1Database();
      try {
        await _runAndVerify(file);
      } finally {
        if (await file.exists()) await file.delete();
      }
    });

    test(
      'v11 → v26 marks legacy recurrence without inferring timezone or inventing instance state',
      () async {
        final file = _createV11Database();
        try {
          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final todos = await (db.select(
              db.todos,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(todos, hasLength(6));
            expect(todos.first.rrule, isNull);
            expect(todos.first.recurrenceLegacyState, isNull);
            for (final todo in todos.skip(1)) {
              expect(todo.recurrenceLegacyState, 'unknownLegacy');
              expect(todo.recurrenceRevision, 0);
              expect(todo.recurrenceTimeZone, isNull);
              expect(todo.recurrenceAnchorValue, isNull);
              expect(todo.recurrenceRule, isNull);
              expect(todo.recurrenceEvidence, isNull);
            }
            expect(
              todos[1].startDate,
              DateTime.fromMillisecondsSinceEpoch(
                _ts(DateTime.utc(2026, 10, 6, 9)) * 1000,
              ),
            );
            expect(
              todos[2].dueDate,
              DateTime.fromMillisecondsSinceEpoch(
                _ts(DateTime.utc(2026, 10, 7, 17)) * 1000,
              ),
            );
            expect(todos[3].status, 'COMPLETED');
            expect(todos[3].startDate, isNotNull);
            expect(todos[3].dueDate, isNotNull);
            expect(todos[4].deletedAt, isNotNull);
            // v17: the due kind is unknown on legacy rows, never guessed.
            expect(todos[2].dueHasTime, isNull);
            expect(
              (await (db.select(
                db.calendars,
              )).get()).where((row) => row.isDefault).length,
              1,
              reason: 'v17 stamps exactly one Default Calendar',
            );
            expect(todos[1].syncId, 'todo-sync-2');
            expect(await (db.select(db.todoTags)).get(), hasLength(1));
            expect(await (db.select(db.attachments)).get(), hasLength(1));
            expect(await (db.select(db.reminders)).get(), hasLength(1));
            expect(await (db.select(db.taskAllocations)).get(), hasLength(1));
            expect(await (db.select(db.taskInstanceStates)).get(), isEmpty);
          } finally {
            await db.close();
          }
          final reopened = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(
              (await (reopened.select(reopened.todos)).get()),
              hasLength(6),
            );
          } finally {
            await reopened.close();
          }
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test('fresh database at v26 initializes correctly', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      try {
        expect(db.schemaVersion, 27);
        expect(db.migration.onCreate, isNotNull);
        expect(db.migration.onUpgrade, isNotNull);

        final calendars = await (db.select(db.calendars)).get();
        expect(calendars.length, 1);
        expect(calendars.first.name, 'Personal');
        expect(calendars.first.isDefault, isTrue);
      } finally {
        await db.close();
      }
    });

    test('schema snapshot exists for v17', () async {
      final schemaFile = File(
        'drift_schemas/app_database/drift_schema_v18.json',
      );
      expect(
        await schemaFile.exists(),
        true,
        reason: 'Run `dart run drift_dev make-migrations` to generate',
      );
    });

    test(
      'physical v16 with user_version 9 upgrades to v26 and preserves data',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 9);
          final allocationsBefore = _allocationFingerprints(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            final todos = await (db.select(
              db.todos,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(todos, hasLength(6));
            final recurring = todos.singleWhere((row) => row.id == 6);
            expect(recurring.recurrenceLegacyState, 'knownZoned');
            expect(recurring.recurrenceRevision, 2);
            expect(recurring.recurrenceTimeZone, 'Asia/Hong_Kong');
            expect(recurring.recurrenceAnchorValue, '2026-10-07T17:00:00');
            expect(recurring.recurrenceRule, 'FREQ=WEEKLY;INTERVAL=1;BYDAY=TU');
            expect(recurring.dueHasTime, isNull);
            expect(recurring.completionReversibleUntil, isNull);

            final events = await (db.select(
              db.events,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(events, hasLength(2));
            expect(events.first.exdates, '2026-10-13T09:00:00Z');
            expect(events.first.icsUid, 'uid-1');
            expect(events.first.syncId, 'event-sync-1');
            expect(events.first.serverRev, 2);

            final calendars = await db.select(db.calendars).get();
            expect(calendars, hasLength(1));
            expect(calendars.single.name, 'Personal');
            expect(calendars.single.syncId, 'cal-sync-1');
            expect(calendars.single.serverRev, 0);
            expect(
              calendars.single.isDefault,
              isTrue,
              reason: 'v17 stamps exactly one Default Calendar',
            );

            final allocations = await (db.select(
              db.taskAllocations,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(allocations, hasLength(3));
            expect(
              allocations.singleWhere((row) => row.id == 3).occurrenceId,
              'v1:DT:2026-10-12T09:00:00@Asia/Hong_Kong',
            );
            expect(allocations.first.todoSyncId, 'todo-sync-2');
            expect(allocations.first.syncId, 'alloc-sync-1');
            expect(allocations.first.serverRev, 2);

            final reminders = await (db.select(
              db.reminders,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(reminders, hasLength(3));
            expect(reminders[0].offsetSeconds, 3600);
            expect(reminders[1].offsetSeconds, 900);
            expect(reminders[2].offsetSeconds, isNull);

            expect(await db.select(db.taskInstanceStates).get(), hasLength(1));
            expect(await db.select(db.syncOutbox).get(), hasLength(1));
            expect(await db.select(db.todoTags).get(), hasLength(1));
            expect(await db.select(db.attachments).get(), hasLength(1));

            final integrity = await db
                .customSelect('PRAGMA integrity_check')
                .getSingle();
            expect(integrity.data.values.first, 'ok');
            expect(
              await db.customSelect('PRAGMA foreign_key_check').get(),
              isEmpty,
            );
            expect(await _tableExists(db, 'task_allocations_v10'), isFalse);
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 27);
          expect(_allocationFingerprints(file), allocationsBefore);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test('reopening a repaired database is idempotent', () async {
      final file = _createV16Database();
      try {
        _setUserVersion(file, 9);
        await _openAndClose(file);
        final firstDump = _dump(file);
        await _openAndClose(file);
        expect(_dump(file), firstDump);
        expect(_userVersion(file), 27);
      } finally {
        if (await file.exists()) await file.delete();
      }
    });

    test(
      'a complete physical v27 schema with a stale marker repairs only the marker',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 9);
          await _openAndClose(file);
          final before = _dump(file);

          for (final marker in [9, 12]) {
            _setUserVersion(file, marker);
            await _openAndClose(file);
            expect(_userVersion(file), 27);
            expect(_dump(file), before);
          }
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test('downgrade is refused without rewriting the marker', () async {
      final file = _createV16Database();
      try {
        _setUserVersion(file, 9);
        await _openAndClose(file);
        final before = _dump(file);

        final db = _V9ProbeDatabase(NativeDatabase(file));
        try {
          await expectLater(
            db.customSelect('SELECT 1 FROM todos').get(),
            throwsA(isA<DatabaseDowngradeException>()),
          );
        } finally {
          await db.close();
        }

        expect(_userVersion(file), 27);
        expect(_dump(file), before);
      } finally {
        if (await file.exists()) await file.delete();
      }
    });

    test('genuine v9 upgrades to v26 and marks legacy recurrence', () async {
      final file = _createLegacyDatabase(9);
      try {
        final db = AppDatabase.forExecutor(NativeDatabase(file));
        try {
          expect(db.schemaVersion, 27);
          final todos = await (db.select(
            db.todos,
          )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
          expect(todos, hasLength(6));
          expect(todos.first.recurrenceLegacyState, isNull);
          for (final todo in todos.skip(1)) {
            expect(todo.recurrenceLegacyState, 'unknownLegacy');
            expect(todo.recurrenceRevision, 0);
          }
          expect(await db.select(db.taskAllocations).get(), isEmpty);
          expect(await db.select(db.taskInstanceStates).get(), isEmpty);
          expect(await _tableExists(db, 'task_allocations_v10'), isFalse);
          final calendars = await db.select(db.calendars).get();
          expect(calendars.single.isDefault, isTrue);
        } finally {
          await db.close();
        }
        expect(_userVersion(file), 27);
      } finally {
        if (await file.exists()) await file.delete();
      }
    });

    test(
      'v10 upgrades through the allocation rebuild without losing rows',
      () async {
        final file = _createLegacyDatabase(10);
        try {
          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final allocations = await (db.select(
              db.taskAllocations,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            expect(allocations, hasLength(1));
            expect(allocations.single.todoId, 6);
            expect(allocations.single.occurrenceId, isNull);
            expect(allocations.single.todoSyncId, isNull);
            expect(allocations.single.syncId, isNull);
            expect(allocations.single.serverRev, 0);
            expect(await _tableExists(db, 'task_allocations_v10'), isFalse);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'physical v10 with a v9 marker upgrades without an untyped index failure',
      () async {
        final file = _createLegacyDatabase(10);
        try {
          _setUserVersion(file, 9);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final allocations = await db.select(db.taskAllocations).get();
            expect(allocations, hasLength(1));
            final allocation = allocations.single;
            expect(allocation.id, 1);
            expect(allocation.todoId, 6);
            expect(allocation.occurrenceId, isNull);
            expect(allocation.state, 'active');
            final indexRows = await db
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type = 'index' "
                  "AND tbl_name = 'task_allocations'",
                )
                .get();
            expect(
              {for (final row in indexRows) row.data['name'] as String},
              containsAll([
                'task_allocations_todo_id',
                'task_allocations_todo_sync_id',
                'task_allocations_sync_id',
                'task_allocations_time_range',
              ]),
            );
            expect(await _tableExists(db, 'task_allocations_v10'), isFalse);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'a partially upgraded v10 allocation table keeps columns it already has',
      () async {
        final file = _createLegacyDatabase(10);
        try {
          final raw = sqlite3.open(file.path);
          try {
            raw.execute(
              'ALTER TABLE task_allocations ADD COLUMN occurrence_id TEXT',
            );
            raw.execute(
              "UPDATE task_allocations SET occurrence_id = 'partial-occ' "
              'WHERE id = 1',
            );
          } finally {
            raw.dispose();
          }

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            final allocation =
                (await db.select(db.taskAllocations).get()).single;
            expect(allocation.id, 1);
            expect(allocation.todoId, 6);
            expect(allocation.occurrenceId, 'partial-occ');
            expect(allocation.todoSyncId, isNull);
            expect(allocation.syncId, isNull);
            expect(allocation.serverRev, 0);
            expect(allocation.state, 'active');
            expect(await _tableExists(db, 'task_allocations_v10'), isFalse);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'allocation rebuild refuses unknown columns instead of dropping their data',
      () async {
        final file = _createLegacyDatabase(10);
        try {
          final raw = sqlite3.open(file.path);
          try {
            raw.execute(
              'ALTER TABLE task_allocations ADD COLUMN extra_note TEXT',
            );
            raw.execute(
              "UPDATE task_allocations SET extra_note = 'keep me' WHERE id = 1",
            );
          } finally {
            raw.dispose();
          }
          final before = _dump(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            await expectLater(
              db.customSelect('SELECT 1 FROM todos').get(),
              throwsA(isA<DatabaseSchemaMismatchException>()),
            );
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 10);
          expect(_dump(file), before);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    for (final keepEmptyTarget in [false, true]) {
      test('a leftover task_allocations_v10 '
          '(${keepEmptyTarget ? 'next to an empty target table' : 'with no live table'}) '
          'fails closed without touching either copy', () async {
        final file = _createLeftoverAllocationsDatabase(
          keepEmptyTarget: keepEmptyTarget,
          marker: 9,
        );
        try {
          final before = _dump(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            await expectLater(
              db.customSelect('SELECT 1 FROM todos').get(),
              throwsA(isA<DatabaseSchemaMismatchException>()),
            );
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 9);
          expect(_dump(file), before);

          final raw = sqlite3.open(file.path);
          try {
            final leftover = raw.select(
              'SELECT COUNT(*) AS count FROM task_allocations_v10',
            );
            expect(leftover.first['count'], 1);
            final live = raw.select(
              'SELECT COUNT(*) AS count FROM sqlite_master '
              "WHERE type = 'table' AND name = 'task_allocations'",
            );
            expect(live.first['count'], keepEmptyTarget ? 1 : 0);
            if (keepEmptyTarget) {
              final liveRows = raw.select(
                'SELECT COUNT(*) AS count FROM task_allocations',
              );
              expect(liveRows.first['count'], 0);
            }
          } finally {
            raw.dispose();
          }
        } finally {
          if (await file.exists()) await file.delete();
        }
      });
    }

    test(
      'a v16 schema with marker 11 and a missing v13 column repairs without demoting knownZoned',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 11);
          final raw = sqlite3.open(file.path);
          try {
            raw.execute('ALTER TABLE todos DROP COLUMN recurrence_evidence');
          } finally {
            raw.dispose();
          }

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            final row = await db
                .customSelect(
                  'SELECT recurrence_legacy_state, recurrence_revision, '
                  'recurrence_time_zone, recurrence_evidence '
                  'FROM todos WHERE id = 6',
                )
                .getSingle();
            expect(row.data['recurrence_legacy_state'], 'knownZoned');
            expect(row.data['recurrence_revision'], 2);
            expect(row.data['recurrence_time_zone'], 'Asia/Hong_Kong');
            expect(row.data['recurrence_evidence'], isNull);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test('a physical v20 schema adds effort_minutes without touching to-do data', () async {
      final file = _createV16Database();
      try {
        // Build a real v20 physical database first via the previous migration
        // target, then drop back to the exact v20 column set before opening
        // the current build: every existing row must survive with a NULL
        // effort estimate.
        _setUserVersion(file, 9);
        await _openAndClose(file);
        final raw = sqlite3.open(file.path);
        try {
          raw.execute('ALTER TABLE todos DROP COLUMN effort_minutes');
          raw.execute('PRAGMA user_version = 20');
        } finally {
          raw.dispose();
        }
        final summariesBefore = _todoSummaries(file);
        final db = AppDatabase.forExecutor(NativeDatabase(file));
        try {
          expect(db.schemaVersion, 27);
          final todos = await db.select(db.todos).get();
          expect(todos, hasLength(6));
          expect(todos.every((row) => row.effortMinutes == null), isTrue);
        } finally {
          await db.close();
        }
        expect(_userVersion(file), 27);
        expect(_todoSummaries(file), summariesBefore);
      } finally {
        if (await file.exists()) await file.delete();
      }
    });

    test(
      'a migration that leaves an unexpected object fails closed and rolls back',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 9);
          final raw = sqlite3.open(file.path);
          try {
            raw.execute('ALTER TABLE events DROP COLUMN exdates');
            raw.execute('ALTER TABLE todos ADD COLUMN future_only INTEGER');
          } finally {
            raw.dispose();
          }
          final before = _dump(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            await expectLater(
              db.customSelect('SELECT 1 FROM todos').get(),
              throwsA(isA<DatabaseSchemaMismatchException>()),
            );
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 9);
          expect(_dump(file), before);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'a failed post-migration check rolls back DDL that already ran',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 9);
          final raw = sqlite3.open(file.path);
          try {
            raw.execute('ALTER TABLE events DROP COLUMN exdates');
            raw.execute('ALTER TABLE todos DROP COLUMN deleted_at');
          } finally {
            raw.dispose();
          }
          final before = _dump(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            await expectLater(
              db.customSelect('SELECT 1 FROM todos').get(),
              throwsA(isA<DatabaseSchemaMismatchException>()),
            );
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 9);
          expect(_dump(file), before);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'a hybrid schema with an unexpected table fails closed and preserves data',
      () async {
        final file = _createV16Database();
        try {
          _setUserVersion(file, 9);
          final raw = sqlite3.open(file.path);
          try {
            raw.execute('CREATE TABLE future_only (id INTEGER PRIMARY KEY)');
          } finally {
            raw.dispose();
          }
          final before = _dump(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            await expectLater(
              db.customSelect('SELECT 1 FROM todos').get(),
              throwsA(isA<DatabaseSchemaMismatchException>()),
            );
          } finally {
            await db.close();
          }

          expect(_userVersion(file), 9);
          expect(_dump(file), before);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'physical v23 upgrades legacy project tags into explicit spaces and provenance',
      () async {
        final file = File(
          '${Directory.systemTemp.path}/test_migrate_v23_'
          '${DateTime.now().microsecondsSinceEpoch}.db',
        );
        try {
          final seed = AppDatabase.forExecutor(NativeDatabase(file));
          final calendar = await (seed.select(seed.calendars)).getSingle();
          final legacyTodoId = await seed
              .into(seed.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendar.id,
                  summary: 'Legacy project task',
                  syncId: const Value('todo-sync-legacy'),
                ),
              );
          final plainTodoId = await seed
              .into(seed.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendar.id,
                  summary: 'Plain task with Agent tag',
                ),
              );
          final legacyTagId = await seed
              .into(seed.tags)
              .insert(
                TagsCompanion.insert(
                  name: 'project:Legacy Project',
                  syncId: const Value('tag-sync-legacy'),
                ),
              );
          final agentTagId = await seed
              .into(seed.tags)
              .insert(TagsCompanion.insert(name: 'Agent'));
          await seed
              .into(seed.todoTags)
              .insert(
                TodoTagsCompanion.insert(
                  todoId: legacyTodoId,
                  tagId: legacyTagId,
                  syncId: const Value('link-sync-legacy'),
                ),
              );
          await seed
              .into(seed.todoTags)
              .insert(
                TodoTagsCompanion.insert(
                  todoId: legacyTodoId,
                  tagId: agentTagId,
                ),
              );
          await seed
              .into(seed.todoTags)
              .insert(
                TodoTagsCompanion.insert(
                  todoId: plainTodoId,
                  tagId: agentTagId,
                ),
              );
          await seed.close();

          final raw = sqlite3.open(file.path);
          try {
            raw.execute('DROP TABLE spaces');
            raw.execute('ALTER TABLE todos DROP COLUMN space_id');
            raw.execute('ALTER TABLE todos DROP COLUMN created_by');
            raw.execute('ALTER TABLE todos DROP COLUMN last_modified_by');
            raw.execute('ALTER TABLE task_allocations DROP COLUMN created_by');
            raw.execute(
              'ALTER TABLE task_allocations DROP COLUMN last_modified_by',
            );
            raw.execute('PRAGMA user_version = 23');
          } finally {
            raw.dispose();
          }

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final spaces = await db.select(db.spaces).get();
            expect(
              spaces.map((space) => space.slug).toSet(),
              containsAll(['personal', 'shared', 'legacy-project']),
            );
            final legacySpace = spaces.singleWhere(
              (space) => space.slug == 'legacy-project',
            );
            expect(legacySpace.name, 'Legacy Project');
            expect(legacySpace.kind, 'project');
            expect(legacySpace.syncId, isNotNull);

            final todos = await (db.select(
              db.todos,
            )..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
            final legacyTodo = todos.singleWhere((row) => row.id == legacyTodoId);
            expect(legacyTodo.spaceId, 'legacy-project');
            expect(legacyTodo.createdBy, 'agent');
            expect(legacyTodo.lastModifiedBy, 'agent');
            final plainTodo = todos.singleWhere((row) => row.id == plainTodoId);
            expect(plainTodo.spaceId, 'personal');
            expect(plainTodo.createdBy, 'agent');
            expect(plainTodo.lastModifiedBy, 'agent');

            final tags = await db.select(db.tags).get();
            expect(tags.map((tag) => tag.name), ['Agent']);
            final links = await db.select(db.todoTags).get();
            expect(links, hasLength(2));
            expect(links.every((link) => link.tagId == agentTagId), isTrue);

            final outbox = await db.select(db.syncOutbox).get();
            bool hasOp(
              String type,
              String op,
              bool Function(Map<String, dynamic>? payload) matches,
            ) => outbox.any((entry) {
              if (entry.type != type || entry.op != op) return false;
              final payload = entry.payloadJson == null
                  ? null
                  : jsonDecode(entry.payloadJson!) as Map<String, dynamic>;
              return matches(payload);
            });
            expect(
              hasOp(
                'space',
                'upsert',
                (payload) => payload?['slug'] == 'legacy-project',
              ),
              isTrue,
            );
            expect(
              hasOp(
                'todo',
                'upsert',
                (payload) => payload?['spaceId'] == 'legacy-project',
              ),
              isTrue,
            );
            expect(
              hasOp('tag', 'delete', (_) => true),
              isTrue,
            );
            expect(
              hasOp('tag_association', 'delete', (_) => true),
              isTrue,
            );
            expect(
              outbox.any(
                (entry) =>
                    entry.recordId == 'todo-sync-legacy' &&
                    entry.type == 'todo' &&
                    entry.op == 'upsert',
              ),
              isTrue,
            );
          } finally {
            await db.close();
          }
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'physical v24 upgrades to v25 by adding import_checkpoints without touching data',
      () async {
        final file = File(
          '${Directory.systemTemp.path}/test_migrate_v24_'
          '${DateTime.now().microsecondsSinceEpoch}.db',
        );
        try {
          final seed = AppDatabase.forExecutor(NativeDatabase(file));
          final calendar = await (seed.select(seed.calendars)).getSingle();
          await seed
              .into(seed.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendar.id,
                  summary: 'Keep me across v25',
                ),
              );
          await seed.close();

          final raw = sqlite3.open(file.path);
          try {
            raw.execute('DROP TABLE import_checkpoints');
            raw.execute('PRAGMA user_version = 24');
          } finally {
            raw.dispose();
          }

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            expect(await _tableExists(db, 'import_checkpoints'), isTrue);
            expect(await db.select(db.importCheckpoints).get(), isEmpty);
            final todos = await db.select(db.todos).get();
            expect(todos.single.summary, 'Keep me across v25');
            await db
                .into(db.importCheckpoints)
                .insert(
                  ImportCheckpointsCompanion.insert(
                    sourceHash: 'abc',
                    format: 'csv',
                    calendarId: calendar.id,
                    totalRows: 2,
                  ),
                );
            expect(await db.select(db.importCheckpoints).get(), hasLength(1));
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'physical v25 upgrades to v26 by adding ai_autonomy columns without touching data',
      () async {
        final file = File(
          '${Directory.systemTemp.path}/test_migrate_v25_'
          '${DateTime.now().microsecondsSinceEpoch}.db',
        );
        try {
          final seed = AppDatabase.forExecutor(NativeDatabase(file));
          final calendar = await seed.select(seed.calendars).getSingle();
          await seed
              .into(seed.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendar.id,
                  summary: 'Keep me across v26',
                  description: const Value('notes stay'),
                  effortMinutes: const Value(45),
                  spaceId: const Value('personal'),
                  createdBy: const Value('agent'),
                  syncId: const Value('todo-v25-sync'),
                ),
              );
          await seed.close();

          final raw = sqlite3.open(file.path);
          try {
            raw.execute('ALTER TABLE todos DROP COLUMN ai_autonomy');
            raw.execute('ALTER TABLE todos DROP COLUMN ai_autonomy_reason');
            raw.execute('PRAGMA user_version = 25');
          } finally {
            raw.dispose();
          }
          final summariesBefore = _todoSummaries(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final todos = await db.select(db.todos).get();
            expect(todos, hasLength(1));
            final todo = todos.single;
            expect(todo.summary, 'Keep me across v26');
            expect(todo.description, 'notes stay');
            expect(todo.effortMinutes, 45);
            expect(todo.spaceId, 'personal');
            expect(todo.createdBy, 'agent');
            expect(todo.syncId, 'todo-v25-sync');
            // Old rows stay unjudged; nothing guesses a judgement.
            expect(todo.aiAutonomy, isNull);
            expect(todo.aiAutonomyReason, isNull);
            expect(await _tableExists(db, 'import_checkpoints'), isTrue);
            expect(await db.select(db.importCheckpoints).get(), isEmpty);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
          expect(_todoSummaries(file), summariesBefore);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );

    test(
      'physical v26 upgrades to v27 by adding lease columns and agent_runs without touching data',
      () async {
        final file = File(
          '${Directory.systemTemp.path}/test_migrate_v26_'
          '${DateTime.now().microsecondsSinceEpoch}.db',
        );
        try {
          final seed = AppDatabase.forExecutor(NativeDatabase(file));
          final calendar = await seed.select(seed.calendars).getSingle();
          await seed
              .into(seed.todos)
              .insert(
                TodosCompanion.insert(
                  calendarId: calendar.id,
                  summary: 'Keep me across v27',
                  description: const Value('notes stay'),
                  effortMinutes: const Value(30),
                  aiAutonomy: const Value('autonomous'),
                  syncId: const Value('todo-v26-phys'),
                ),
              );
          await seed.close();

          final raw = sqlite3.open(file.path);
          try {
            raw.execute('DROP TABLE agent_runs');
            raw.execute('ALTER TABLE todos DROP COLUMN claimed_by_agent');
            raw.execute('ALTER TABLE todos DROP COLUMN claimed_by_model');
            raw.execute('ALTER TABLE todos DROP COLUMN claim_token');
            raw.execute('ALTER TABLE todos DROP COLUMN claimed_at');
            raw.execute('ALTER TABLE todos DROP COLUMN claim_expires_at');
            raw.execute('PRAGMA user_version = 26');
          } finally {
            raw.dispose();
          }
          final summariesBefore = _todoSummaries(file);

          final db = AppDatabase.forExecutor(NativeDatabase(file));
          try {
            expect(db.schemaVersion, 27);
            final todo = (await db.select(db.todos).get()).single;
            expect(todo.summary, 'Keep me across v27');
            expect(todo.effortMinutes, 30);
            expect(todo.aiAutonomy, 'autonomous');
            expect(todo.claimedByAgent, isNull);
            expect(todo.claimedByModel, isNull);
            expect(todo.claimToken, isNull);
            expect(todo.claimedAt, isNull);
            expect(todo.claimExpiresAt, isNull);
            expect(await _tableExists(db, 'agent_runs'), isTrue);
            expect(await db.select(db.agentRuns).get(), isEmpty);
          } finally {
            await db.close();
          }
          expect(_userVersion(file), 27);
          expect(_todoSummaries(file), summariesBefore);
        } finally {
          if (await file.exists()) await file.delete();
        }
      },
    );
  });
}
