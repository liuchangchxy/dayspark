import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'tables/calendars_table.dart';
import 'tables/events_table.dart';
import 'tables/todos_table.dart';
import 'tables/tags_table.dart';
import 'tables/event_tags_table.dart';
import 'tables/todo_tags_table.dart';
import 'tables/attachments_table.dart';
import 'tables/reminders_table.dart';
import 'tables/sync_outbox_table.dart';
import 'tables/task_allocations_table.dart';
import 'tables/task_instance_states_table.dart';
import 'tables/system_calendar_links_table.dart';
import 'tables/todo_templates_table.dart';
import 'tables/spaces_table.dart';
import 'tables/import_checkpoints_table.dart';
import 'tables/agent_runs_table.dart';

import 'daos/calendars_dao.dart';
import 'daos/events_dao.dart';
import 'daos/todos_dao.dart';
import 'daos/todo_templates_dao.dart';

part 'app_database.g.dart';

/// Thrown when the database on disk is newer than this build understands.
///
/// Drift treats any version difference as an "upgrade", including 16 → 9, so a
/// released older build used to run its `from < N` steps (all skipped) and then
/// rewrite `user_version` backwards. Refusing here keeps the file usable by the
/// newer build.
class DatabaseDowngradeException implements Exception {
  const DatabaseDowngradeException({
    required this.fromVersion,
    required this.toVersion,
  });

  final int fromVersion;
  final int toVersion;

  @override
  String toString() =>
      'DatabaseDowngradeException: the database is at schema v$fromVersion, '
      'but this build only supports up to v$toVersion. Nothing was changed; '
      'open the database with a build that understands v$fromVersion, or '
      'restore a backup.';
}

/// Thrown when the physical schema cannot be proven safe to migrate.
///
/// The migration transaction is rolled back, so `user_version` and every row
/// stay exactly as they were before the open attempt.
class DatabaseSchemaMismatchException implements Exception {
  const DatabaseSchemaMismatchException(this.reason);

  final String reason;

  @override
  String toString() => 'DatabaseSchemaMismatchException: $reason';
}

class _SchemaInspection {
  const _SchemaInspection({
    required this.missing,
    required this.unexpected,
    required this.mismatched,
  });

  final List<String> missing;
  final List<String> unexpected;
  final List<String> mismatched;

  bool get isComplete =>
      missing.isEmpty && unexpected.isEmpty && mismatched.isEmpty;
}

String _normalizeSql(String sql) =>
    sql.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String _quoteIdentifier(String name) => '"${name.replaceAll('"', '""')}"';

@DriftDatabase(
  tables: [
    Calendars,
    Events,
    Todos,
    Tags,
    EventTags,
    TodoTags,
    Attachments,
    Reminders,
    SyncOutbox,
    TaskAllocations,
    TaskInstanceStates,
    SystemCalendarLinks,
    TodoTemplates,
    Spaces,
    ImportCheckpoints,
    AgentRuns,
  ],
  daos: [CalendarsDao, EventsDao, TodosDao, TodoTemplatesDao],
)
class AppDatabase extends _$AppDatabase {
  /// Creates a database with a given [executor]. Used by:
  ///   - Flutter app via [openFlutterDatabase] from `connect_flutter.dart`
  ///   - CLI via [AppDatabase.forFile] from `app_database_file.dart`
  ///   - Tests via [AppDatabase.forTesting]
  AppDatabase(super.executor) : isTesting = false;

  AppDatabase.forExecutor(super.executor) : isTesting = false;

  AppDatabase.forTesting(super.executor) : isTesting = true;

  /// True only for databases constructed with [AppDatabase.forTesting].
  ///
  /// Used to isolate tests from host side effects such as mirroring rows into
  /// the device's real CalendarContract / EventKit calendar.
  final bool isTesting;

  @override
  int get schemaVersion => 27;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      // Seed the default local calendar so the app has one from the start.
      // It is marked default because a brand-new database has no other
      // candidate — and every later create must go through the writer that
      // keeps exactly one row flagged.
      await into(calendars).insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          color: const Value('#5F7183'),
          isDefault: const Value(true),
        ),
      );
      await _seedBuiltInSpaces();
    },
    onUpgrade: (Migrator m, int from, int to) async {
      // Drift calls onUpgrade for any version difference, including a
      // downgrade, and then writes `user_version = to` unconditionally. Refuse
      // first so an older build can never stamp a newer physical schema with a
      // lower marker.
      if (to < from) {
        throw DatabaseDowngradeException(fromVersion: from, toVersion: to);
      }
      if (from == to) {
        return;
      }

      // `user_version` is only a hint: a released older build could rewrite it
      // backwards without touching the schema, and an interrupted upgrade
      // could leave DDL committed before the marker advanced. Decide from the
      // physical schema before trusting the marker.
      final before = await _inspectSchema();
      if (before.isComplete) {
        // Every table, column shape and expected index already matches this
        // build; only the marker lagged. Rewriting the marker is safe
        // precisely because that comparison passed.
        await transaction(() async {
          await customStatement('PRAGMA user_version = $to');
        });
        return;
      }
      if (before.missing.isEmpty) {
        throw DatabaseSchemaMismatchException(
          'schema v$from has every object this build expects, but also '
          'unexpected or mismatched objects '
          '(${[...before.unexpected, ...before.mismatched].join('; ')}). '
          'Refusing to guess; no changes were made.',
        );
      }

      await transaction(() async {
        await _runUpgradeSteps(m, from);
        final after = await _inspectSchema();
        if (!after.isComplete) {
          throw DatabaseSchemaMismatchException(
            'migration from v$from did not produce the expected schema'
            '${after.missing.isNotEmpty ? '; missing: ${after.missing.join(', ')}' : ''}'
            '${after.unexpected.isNotEmpty ? '; unexpected: ${after.unexpected.join(', ')}' : ''}'
            '${after.mismatched.isNotEmpty ? '; mismatched: ${after.mismatched.join(', ')}' : ''}. '
            'Rolled back; the database is unchanged.',
          );
        }
        await customStatement('PRAGMA user_version = $to');
      });
    },
  );

  Future<void> _runUpgradeSteps(Migrator m, int from) async {
    // Check before any DDL: creating the missing table first would let the
    // v11 step see a complete column set and skip its own leftover guard,
    // stranding every real allocation row in the renamed table.
    await _rejectLeftoverAllocationRebuild();
    // The former `from < 2` step (create accounts table + add
    // calendars.account_id) is intentionally gone: schema v8 removed both,
    // so recreating them mid-migration would only be dropped again below.
    if (from < 3) {
      await _addColumnIfMissing(m, todos, todos.deletedAt);
    }
    if (from < 4) {
      await _addColumnIfMissing(m, todos, todos.sortOrder);
    }
    if (from < 5) {
      await m.deleteTable('sync_queue');
    }
    if (from < 6) {
      await _addColumnIfMissing(m, events, events.deletedAt);
    }
    if (from < 7) {
      await _addColumnIfMissing(m, todos, todos.parentId);
    }
    if (from < 8) {
      // v8: drop the CalDAV sync columns and the accounts table.
      // dropColumn takes raw SQL names (no camelCase→snake_case conversion).
      await _dropColumnIfPresent(m, calendars, 'account_id');
      await _dropColumnIfPresent(m, calendars, 'caldav_href');
      await _dropColumnIfPresent(m, calendars, 'sync_token');
      await _dropColumnIfPresent(m, calendars, 'etag');
      await _dropColumnIfPresent(m, events, 'uid');
      await _dropColumnIfPresent(m, events, 'etag');
      await _dropColumnIfPresent(m, events, 'is_dirty');
      await _dropColumnIfPresent(m, todos, 'uid');
      await _dropColumnIfPresent(m, todos, 'etag');
      await _dropColumnIfPresent(m, todos, 'is_dirty');
      await m.deleteTable('accounts');
    }
    if (from < 9) {
      // v9: sync outbox + per-record sync identity/rev. Additive only —
      // existing rows keep their data; sync_id stays NULL until the row
      // is first enqueued (NULL means "never pushed").
      await _addColumnIfMissing(m, events, events.syncId);
      await _addColumnIfMissing(m, events, events.serverRev);
      await _addColumnIfMissing(m, todos, todos.syncId);
      await _addColumnIfMissing(m, todos, todos.serverRev);
      await m.createTable(syncOutbox);
    }
    if (from < 10) {
      // Indexes deliberately wait for the v11 step: a physical v10 table is
      // missing todo_sync_id/sync_id, so creating those indexes here aborts
      // with an untyped SqliteException before the rebuild can add them.
      await m.createTable(taskAllocations);
    }
    if (from < 11) {
      await _upgradeTaskAllocationsToV11(m);
    }
    if (from < 12) {
      await _addColumnIfMissing(m, todos, todos.recurrenceAnchorSource);
      await _addColumnIfMissing(m, todos, todos.recurrenceValueType);
      await _addColumnIfMissing(m, todos, todos.recurrenceAnchorValue);
      await _addColumnIfMissing(m, todos, todos.recurrenceTimeZone);
      await _addColumnIfMissing(m, todos, todos.recurrenceRule);
      await _addColumnIfMissing(m, todos, todos.recurrenceLegacyState);
      await _addColumnIfMissing(m, todos, todos.recurrenceRevision);
      // A row that already has a recurrence state was migrated before; never
      // demote knownZoned back to unknownLegacy by replaying this step.
      await customStatement('''
        UPDATE todos
        SET recurrence_legacy_state = 'unknownLegacy', recurrence_revision = 0
        WHERE rrule IS NOT NULL AND recurrence_legacy_state IS NULL
      ''');
    }
    if (from < 13) {
      await _addColumnIfMissing(m, todos, todos.recurrenceEvidence);
    }
    if (from < 14) {
      await m.createTable(taskInstanceStates);
    }
    if (from < 15) {
      await _addColumnIfMissing(m, calendars, calendars.syncId);
      await _addColumnIfMissing(m, events, events.icsUid);
      await _addColumnIfMissing(m, todos, todos.icsUid);
      await _addColumnIfMissing(m, reminders, reminders.syncId);
      await _addColumnIfMissing(m, reminders, reminders.parentSyncId);
      await _addColumnIfMissing(m, reminders, reminders.serverRev);
      await _addColumnIfMissing(m, tags, tags.syncId);
      await _addColumnIfMissing(m, tags, tags.serverRev);
      await _addColumnIfMissing(m, eventTags, eventTags.syncId);
      await _addColumnIfMissing(m, eventTags, eventTags.serverRev);
      await _addColumnIfMissing(m, todoTags, todoTags.syncId);
      await _addColumnIfMissing(m, todoTags, todoTags.serverRev);
      await _addColumnIfMissing(m, attachments, attachments.syncId);
      await _addColumnIfMissing(m, attachments, attachments.parentSyncId);
      await _addColumnIfMissing(m, attachments, attachments.serverFileRef);
      await _addColumnIfMissing(m, attachments, attachments.serverRev);
    }
    if (from < 16) {
      // EXDATE on the event row: "delete this occurrence" needs to leave the
      // series intact, and a nullable column costs no rewrite.
      await _addColumnIfMissing(m, events, events.exdates);
    }
    if (from < 17) {
      // R9.1 §23 P0: an explicit due-date kind on every todo, and a
      // persisted Default Calendar. Existing rows keep dueHasTime NULL —
      // unknown, which the readers treat as the old midnight rule — until a
      // write stamps the real answer.
      await _addColumnIfMissing(m, todos, todos.dueHasTime);
      await _addColumnIfMissing(m, calendars, calendars.isDefault);
      // The flag is repaired after every column is in place (below): a
      // select reads the whole row, so touching calendars here would read
      // columns added by later steps as missing.
    }
    if (from < 18) {
      // R9.1 §8.4: the window in which cancelling a completion also restores
      // the plan it released. Null on every existing row — nothing was
      // completed with an undo window in mind.
      await _addColumnIfMissing(m, todos, todos.completionReversibleUntil);
    }
    if (from < 19) {
      // R9.1 §23 P0: calendars become a sync entity (identity / name /
      // colour / Default flag). Existing rows keep rev 0 and sync_id NULL;
      // the first enqueue assigns the identity, exactly like other types.
      await _addColumnIfMissing(m, calendars, calendars.serverRev);
    }
    if (from < 20) {
      // R9.1 recurring reminders: the reminder stores the rule (offset from
      // the parent's reference), not only a materialised instant. Backfill
      // from the current pair so every existing reminder keeps its lead
      // time; parents without a reference leave the column NULL.
      await _addColumnIfMissing(m, reminders, reminders.offsetSeconds);
      await customStatement('''
        UPDATE reminders
        SET offset_seconds = (
          CASE parent_type
            WHEN 'event' THEN (
              SELECT start_dt FROM events WHERE events.id = reminders.parent_id
            )
            ELSE (
              SELECT due_date FROM todos WHERE todos.id = reminders.parent_id
            )
          END
        ) - trigger_time
        WHERE offset_seconds IS NULL
      ''');
    }
    if (from < 21) {
      // R9.1 §13.8: estimated effort in minutes. Existing rows stay NULL
      // (not estimated) — nothing invents an estimate for old todos.
      await _addColumnIfMissing(m, todos, todos.effortMinutes);
    }
    if (from < 22) {
      // R11: local-only mapping between DaySpark records and the events
      // mirrored into the dedicated “DaySpark” system calendar. Additive;
      // every existing row keeps its data.
      await m.createTable(systemCalendarLinks);
      await customStatement(
        'CREATE INDEX IF NOT EXISTS system_calendar_links_system_event_id '
        'ON system_calendar_links (system_event_id)',
      );
    }
    if (from < 23) {
      // R12 #3: local-only reusable to-do templates. Additive; every existing
      // row keeps its data.
      await m.createTable(todoTemplates);
    }
    if (from < 24) {
      // Explicit spaces and task provenance. Additive schema first; data
      // backfill runs below once every column exists.
      await m.createTable(spaces);
      await _addColumnIfMissing(m, todos, todos.spaceId);
      await _addColumnIfMissing(m, todos, todos.createdBy);
      await _addColumnIfMissing(m, todos, todos.lastModifiedBy);
      await _addColumnIfMissing(m, taskAllocations, taskAllocations.createdBy);
      await _addColumnIfMissing(
        m,
        taskAllocations,
        taskAllocations.lastModifiedBy,
      );
    }
    if (from < 25) {
      // P2-6: local-only tabular import checkpoints (S-09). Additive; every
      // existing row keeps its data.
      await m.createTable(importCheckpoints);
      await customStatement(
        'CREATE UNIQUE INDEX IF NOT EXISTS import_checkpoints_source_calendar '
        'ON import_checkpoints (source_hash, calendar_id)',
      );
    }
    if (from < 26) {
      // R9.1 §53: AI autonomy judgement on todos. Existing rows stay NULL
      // (not judged) — nothing guesses a judgement for old todos.
      await _addColumnIfMissing(m, todos, todos.aiAutonomy);
      await _addColumnIfMissing(m, todos, todos.aiAutonomyReason);
    }
    if (from < 27) {
      // Agent polling dispatch & efficiency evaluation: 5 nullable lease hot
      // columns on todos (existing rows remain NULL) plus agent_runs history.
      await _addColumnIfMissing(m, todos, todos.claimedByAgent);
      await _addColumnIfMissing(m, todos, todos.claimedByModel);
      await _addColumnIfMissing(m, todos, todos.claimToken);
      await _addColumnIfMissing(m, todos, todos.claimedAt);
      await _addColumnIfMissing(m, todos, todos.claimExpiresAt);
      await m.createTable(agentRuns);
      await customStatement(
        'CREATE INDEX IF NOT EXISTS agent_runs_todo_sync_id '
        'ON agent_runs (todo_sync_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS agent_runs_status_started_at '
        'ON agent_runs (status, started_at)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS agent_runs_agent_model '
        'ON agent_runs (agent_name, model_id)',
      );
    }
    // Ensure default calendar exists for existing installs.
    if (from >= 1) {
      await _ensureDefaultCalendar();
      await _seedBuiltInSpaces();
    }
    if (from < 24) {
      await _migrateLegacyProjectTagsToSpaces();
    }
  }

  /// Adds a column only when the table does not already have it.
  ///
  /// Older builds only guarded the v16–v19 column adds; v1–v15 still called
  /// `addColumn`/`dropColumn` unconditionally. The schema is the truth, so
  /// every structural step checks the physical table first.
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, dynamic> table,
    GeneratedColumn<Object> column,
  ) async {
    final columns = await _columnNames(table.actualTableName);
    if (!columns.contains(column.name)) {
      await m.addColumn(table, column);
    }
  }

  Future<void> _dropColumnIfPresent(
    Migrator m,
    TableInfo<Table, dynamic> table,
    String column,
  ) async {
    final columns = await _columnNames(table.actualTableName);
    if (columns.contains(column)) {
      await m.dropColumn(table, column);
    }
  }

  Future<Set<String>> _columnNames(String table) async {
    final rows = await customSelect(
      'PRAGMA table_info(${_quoteIdentifier(table)})',
    ).get();
    return {for (final row in rows) row.data['name'] as String};
  }

  Future<void> _rejectLeftoverAllocationRebuild() async {
    final leftover = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name = 'task_allocations_v10'",
    ).get();
    if (leftover.isNotEmpty) {
      throw const DatabaseSchemaMismatchException(
        'found a leftover task_allocations_v10 table; a previous v11 rebuild '
        'was interrupted. Refusing to guess which copy is authoritative. '
        'Rolled back; the database is unchanged.',
      );
    }
  }

  Future<void> _createAllocationIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS task_allocations_todo_id '
      'ON task_allocations (todo_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS task_allocations_todo_sync_id '
      'ON task_allocations (todo_sync_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS task_allocations_sync_id '
      'ON task_allocations (sync_id)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS task_allocations_time_range '
      'ON task_allocations (start_at, end_at)',
    );
  }

  Future<void> _upgradeTaskAllocationsToV11(Migrator m) async {
    final columns = await _columnNames('task_allocations');
    if (columns.isEmpty) {
      await m.createTable(taskAllocations);
      await _createAllocationIndexes();
      return;
    }

    const targetColumns = {
      'id',
      'todo_id',
      'todo_sync_id',
      'occurrence_id',
      'start_at',
      'end_at',
      'state',
      'created_at',
      'updated_at',
      'sync_id',
      'server_rev',
      // v24 provenance columns: a freshly created table already carries them,
      // while a rebuild from a physical v10 table adds them in the v24 step.
      'created_by',
      'last_modified_by',
    };
    final unexpected = columns.difference(targetColumns).toList()..sort();
    if (unexpected.isNotEmpty) {
      throw DatabaseSchemaMismatchException(
        'task_allocations has unexpected columns (${unexpected.join(', ')}); '
        'refusing to rebuild it and discard their data. Rolled back; the '
        'database is unchanged.',
      );
    }

    const newColumns = {
      'todo_sync_id',
      'occurrence_id',
      'sync_id',
      'server_rev',
    };
    if (newColumns.every(columns.contains)) {
      await _createAllocationIndexes();
      return;
    }

    const baseColumns = {
      'id',
      'todo_id',
      'start_at',
      'end_at',
      'state',
      'created_at',
      'updated_at',
    };
    if (!baseColumns.every(columns.contains)) {
      final missing = baseColumns.difference(columns).toList()..sort();
      throw DatabaseSchemaMismatchException(
        'task_allocations is missing base columns (${missing.join(', ')}); '
        'refusing to rebuild it. Rolled back; the database is unchanged.',
      );
    }

    // Copy every column the old table actually has, so a partially upgraded
    // table does not lose whatever it already stored.
    final copied = <String>[
      'id',
      'todo_id',
      columns.contains('todo_sync_id') ? 'todo_sync_id' : 'NULL',
      columns.contains('occurrence_id') ? 'occurrence_id' : 'NULL',
      'start_at',
      'end_at',
      "COALESCE(state, 'active')",
      'created_at',
      'updated_at',
      columns.contains('sync_id') ? 'sync_id' : 'NULL',
      columns.contains('server_rev') ? 'COALESCE(server_rev, 0)' : '0',
    ].join(', ');

    await customStatement('DROP INDEX IF EXISTS task_allocations_todo_id');
    await customStatement('DROP INDEX IF EXISTS task_allocations_todo_sync_id');
    await customStatement('DROP INDEX IF EXISTS task_allocations_sync_id');
    await customStatement('DROP INDEX IF EXISTS task_allocations_time_range');
    await customStatement(
      'ALTER TABLE task_allocations RENAME TO task_allocations_v10',
    );
    await customStatement('''
      CREATE TABLE IF NOT EXISTS "task_allocations" (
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
      );
    ''');
    await customStatement('''
      INSERT INTO task_allocations (
        id, todo_id, todo_sync_id, occurrence_id, start_at, end_at, state,
        created_at, updated_at, sync_id, server_rev
      )
      SELECT $copied
      FROM task_allocations_v10
    ''');
    await customStatement('DROP TABLE task_allocations_v10');
    await _createAllocationIndexes();
  }

  Future<void> _seedBuiltInSpaces() async {
    final existing = await (select(spaces)).get();
    final slugs = {for (final row in existing) row.slug};
    if (!slugs.contains(personalSpaceSlug)) {
      await into(spaces).insert(
        SpacesCompanion.insert(
          slug: personalSpaceSlug,
          name: personalSpaceName,
          description: const Value('Personal and daily tasks'),
          kind: const Value(spaceKindPersonal),
          color: const Value('#5F7183'),
          sortOrder: const Value(0),
        ),
      );
    }
    if (!slugs.contains(sharedSpaceSlug)) {
      await into(spaces).insert(
        SpacesCompanion.insert(
          slug: sharedSpaceSlug,
          name: sharedSpaceName,
          description: const Value(sharedSpaceDescription),
          kind: const Value(spaceKindShared),
          color: const Value('#0EA5E9'),
          sortOrder: const Value(1),
        ),
      );
    }
  }

  /// Converts legacy `project:<slug>` tags into explicit project spaces and
  /// task `spaceId` values. Legacy tags and their links are removed after
  /// conversion; affected synced records get outbox ops so peers converge.
  Future<void> _migrateLegacyProjectTagsToSpaces() async {
    await customStatement(
      "UPDATE todos SET space_id = 'personal' WHERE space_id IS NULL",
    );
    await customStatement(
      "UPDATE todos SET created_by = 'human' WHERE created_by IS NULL",
    );
    await customStatement(
      "UPDATE todos SET last_modified_by = 'human' WHERE last_modified_by IS NULL",
    );

    final agentTagRows = await customSelect(
      "SELECT id FROM tags WHERE name = 'Agent'",
    ).get();
    if (agentTagRows.isNotEmpty) {
      final agentTagId = agentTagRows.first.data['id'] as int;
      await customStatement(
        'UPDATE todos SET created_by = \'agent\', last_modified_by = \'agent\' '
        'WHERE id IN (SELECT todo_id FROM todo_tags WHERE tag_id = ?)',
        [agentTagId],
      );
    }

    final legacyTags = await customSelect(
      "SELECT id, name, sync_id, server_rev FROM tags WHERE name LIKE 'project:%'",
    ).get();
    if (legacyTags.isEmpty) return;

    final uuid = const Uuid();
    final nowInstant = DateTime.now().toUtc();
    final now = nowInstant.toIso8601String();
    final nowSeconds = nowInstant.millisecondsSinceEpoch ~/ 1000;
    final tagIdToSlug = <int, String>{};
    final tagIdToRow = <int, Map<String, Object?>>{};
    for (final row in legacyTags) {
      final id = row.data['id'] as int;
      final rawName = (row.data['name'] as String).substring('project:'.length);
      final slug = normalizeSpaceSlug(rawName);
      if (slug == null || isBuiltInSpaceSlug(slug)) continue;
      tagIdToSlug[id] = slug;
      tagIdToRow[id] = row.data;
      final existing = await customSelect(
        'SELECT id FROM spaces WHERE slug = ?',
        variables: [Variable.withString(slug)],
      ).get();
      if (existing.isEmpty) {
        final syncId = uuid.v7();
        await customStatement(
          'INSERT INTO spaces (slug, name, description, kind, color, sort_order, '
          'created_at, updated_at, sync_id, server_rev) '
          "VALUES (?, ?, NULL, 'project', '#5F7183', 2, ?, "
          '?, ?, 0)',
          [
            slug,
            rawName.trim().isEmpty ? slug : rawName.trim(),
            nowSeconds,
            nowSeconds,
            syncId,
          ],
        );
        final payload = jsonEncode(<String, Object?>{
          'slug': slug,
          'name': rawName.trim().isEmpty ? slug : rawName.trim(),
          'description': null,
          'kind': spaceKindProject,
          'color': '#5F7183',
          'sortOrder': 2,
          'deletedAt': null,
          'createdAt': now,
          'updatedAt': now,
        });
        await customStatement(
          'INSERT INTO sync_outbox (op_id, record_id, type, op, payload_json, '
          'base_rev, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
          [
            uuid.v7(),
            syncId,
            RecordType.space.wireName,
            'upsert',
            payload,
            0,
            nowSeconds,
          ],
        );
      }
    }

    for (final entry in tagIdToSlug.entries) {
      final tagId = entry.key;
      final slug = entry.value;
      final links = await customSelect(
        'SELECT todo_id FROM todo_tags WHERE tag_id = ?',
        variables: [Variable.withInt(tagId)],
      ).get();
      for (final link in links) {
        final todoId = link.data['todo_id'] as int;
        final todoRows = await customSelect(
          'SELECT sync_id, server_rev FROM todos WHERE id = ?',
          variables: [Variable.withInt(todoId)],
        ).get();
        await customStatement(
          'UPDATE todos SET space_id = ? WHERE id = ?',
          [slug, todoId],
        );
        if (todoRows.isNotEmpty) {
          final syncId = todoRows.first.data['sync_id'] as String?;
          final baseRev = todoRows.first.data['server_rev'] as int? ?? 0;
          if (syncId != null && syncId.isNotEmpty) {
            await customStatement(
              'INSERT INTO sync_outbox (op_id, record_id, type, op, payload_json, '
              'base_rev, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)',
              [
                uuid.v7(),
                syncId,
                RecordType.todo.wireName,
                'upsert',
                jsonEncode({'spaceId': slug}),
                baseRev,
                nowSeconds,
              ],
            );
          }
        }
      }
    }

    // Remove legacy project tag links and tag rows, queueing tombstones for
    // any that already had a sync identity.
    for (final row in legacyTags) {
      final tagId = row.data['id'] as int;
      final linkRows = await customSelect(
        'SELECT sync_id, server_rev FROM todo_tags WHERE tag_id = ?',
        variables: [Variable.withInt(tagId)],
      ).get();
      for (final link in linkRows) {
        final syncId = link.data['sync_id'] as String?;
        final baseRev = link.data['server_rev'] as int? ?? 0;
        if (syncId != null && syncId.isNotEmpty) {
          await customStatement(
            'INSERT INTO sync_outbox (op_id, record_id, type, op, payload_json, '
            'base_rev, created_at) VALUES (?, ?, ?, ?, NULL, ?, ?)',
            [
              uuid.v7(),
              syncId,
              RecordType.tagAssociation.wireName,
              'delete',
              baseRev,
              nowSeconds,
            ],
          );
        }
      }
      await customStatement('DELETE FROM todo_tags WHERE tag_id = ?', [tagId]);
      final tagSyncId = row.data['sync_id'] as String?;
      final tagBaseRev = row.data['server_rev'] as int? ?? 0;
      if (tagSyncId != null && tagSyncId.isNotEmpty) {
        await customStatement(
          'INSERT INTO sync_outbox (op_id, record_id, type, op, payload_json, '
          'base_rev, created_at) VALUES (?, ?, ?, ?, NULL, ?, ?)',
          [
            uuid.v7(),
            tagSyncId,
            RecordType.tag.wireName,
            'delete',
            tagBaseRev,
            nowSeconds,
          ],
        );
      }
      await customStatement('DELETE FROM tags WHERE id = ?', [tagId]);
    }
    // Unused local map guard (keeps analyzer quiet about row snapshots).
    assert(tagIdToRow.length == tagIdToSlug.length);
  }

  Future<void> _ensureDefaultCalendar() async {
    final existing = await (select(calendars)).get();
    if (existing.isEmpty) {
      await into(calendars).insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          color: const Value('#5F7183'),
          isDefault: const Value(true),
        ),
      );
    } else {
      await _markFirstCalendarDefault();
    }
  }

  /// Exactly one calendar is the default. Picks the lowest id when none is
  /// marked, and repairs the state when several were.
  Future<void> _markFirstCalendarDefault() async {
    final rows = await (select(
      calendars,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    if (rows.isEmpty) return;
    if (rows.where((row) => row.isDefault).length == 1) return;
    final keep = rows.firstWhere(
      (row) => row.isDefault,
      orElse: () => rows.first,
    );
    await (update(calendars)..where((t) => t.isDefault.equals(true))).write(
      const CalendarsCompanion(isDefault: Value(false)),
    );
    await (update(calendars)..where((t) => t.id.equals(keep.id))).write(
      const CalendarsCompanion(isDefault: Value(true)),
    );
  }

  /// Compares the physical schema with this build's declared schema.
  ///
  /// Covers table and column names, column nullability, primary keys, declared
  /// types and the SQL of expected indexes. It deliberately does not compare
  /// column defaults, foreign keys, UNIQUE/CHECK constraints, triggers or
  /// extra indexes: SQLite keeps those as unnormalized DDL that older builds
  /// wrote differently, so rejecting on them would also reject databases that
  /// are safe to migrate. Treat them as residual risk, not a guarantee.
  Future<_SchemaInspection> _inspectSchema() async {
    final missing = <String>[];
    final unexpected = <String>[];
    final mismatched = <String>[];

    final expectedTables = <String, TableInfo<Table, Object?>>{};
    final expectedIndexes = <String, String>{};
    for (final entity in allSchemaEntities) {
      if (entity is TableInfo<Table, Object?>) {
        expectedTables[entity.actualTableName] = entity;
      } else if (entity is Index) {
        expectedIndexes[entity.entityName] =
            entity.createStatementsByDialect[SqlDialect.sqlite] ?? '';
      }
    }

    final actualTableRows = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%'",
    ).get();
    final actualTables = {
      for (final row in actualTableRows) row.data['name'] as String,
    };
    for (final name in actualTables) {
      if (!expectedTables.containsKey(name)) {
        unexpected.add('table $name');
      }
    }

    final typeContext = GenerationContext.fromDb(this);
    for (final entry in expectedTables.entries) {
      if (!actualTables.contains(entry.key)) {
        missing.add('table ${entry.key}');
        continue;
      }
      final table = entry.value;
      final infoRows = await customSelect(
        'PRAGMA table_info(${_quoteIdentifier(entry.key)})',
      ).get();
      final actual = <String, Map<String, Object?>>{
        for (final row in infoRows) row.data['name'] as String: row.data,
      };
      final expected = {
        for (final column in table.$columns) column.name: column,
      };
      for (final column in expected.values) {
        final row = actual[column.name];
        if (row == null) {
          missing.add('${entry.key}.${column.name}');
          continue;
        }
        if ((((row['notnull'] as int?) ?? 0) != 0) != !column.$nullable) {
          mismatched.add('${entry.key}.${column.name} nullability');
        }
        if ((((row['pk'] as int?) ?? 0) != 0) !=
            table.$primaryKey.contains(column)) {
          mismatched.add('${entry.key}.${column.name} primary key');
        }
        final expectedType = column.type.sqlTypeName(typeContext).toUpperCase();
        final actualType = '${row['type'] ?? ''}'.toUpperCase();
        if (expectedType != actualType) {
          mismatched.add(
            '${entry.key}.${column.name} type $actualType != $expectedType',
          );
        }
      }
      for (final name in actual.keys) {
        if (!expected.containsKey(name)) {
          unexpected.add('${entry.key}.$name');
        }
      }
    }

    final actualIndexRows = await customSelect(
      "SELECT name, sql FROM sqlite_master WHERE type = 'index' "
      "AND name NOT LIKE 'sqlite_%' AND sql IS NOT NULL",
    ).get();
    final actualIndexes = {
      for (final row in actualIndexRows)
        row.data['name'] as String: row.data['sql'] as String,
    };
    for (final entry in expectedIndexes.entries) {
      final actual = actualIndexes[entry.key];
      if (actual == null) {
        missing.add('index ${entry.key}');
      } else if (_normalizeSql(actual) != _normalizeSql(entry.value)) {
        mismatched.add('index ${entry.key} definition');
      }
    }

    return _SchemaInspection(
      missing: missing,
      unexpected: unexpected,
      mismatched: mismatched,
    );
  }

  // DAOs
  @override
  CalendarsDao get calendarsDao => CalendarsDao(this);
  @override
  EventsDao get eventsDao => EventsDao(this);
  @override
  TodosDao get todosDao => TodosDao(this);
  @override
  TodoTemplatesDao get todoTemplatesDao => TodoTemplatesDao(this);
}
