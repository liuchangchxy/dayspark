import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart'
    show
        AgentRunStatusWireName,
        agentRunStatusFromRead,
        isBuiltInSpaceSlug,
        normalizeActualMinutesRead,
        normalizeAgentNameRead,
        normalizeAiAutonomyRead,
        normalizeAiAutonomyReasonRead,
        normalizeClaimTokenRead,
        normalizeModelIdRead,
        normalizeOutcomeNotesRead,
        normalizeSpaceSlug,
        personalSpaceSlug;

import '../../data/local/database/app_database.dart';
import 'attachment_files.dart';
import 'system_calendar_sync.dart';
import '../utils/due_semantics.dart';
import '../utils/effort.dart';

/// A restored attachment body written to a temporary file inside the
/// transaction, waiting to be renamed to [destination] once the transaction
/// commits. On rollback the temporary file is deleted so no orphan remains.
typedef _StagedAttachment = ({
  String stagedPath,
  String destination,
  int rowId,
});

/// Full DaySpark native backup & restore service.
///
/// The package is a zip: `db.json` (every table) plus `attachments/<key>`
/// entries holding the attachment bodies. Metadata-only backups look
/// complete but restore into rows whose files nobody has — the blobs are
/// the part that cannot be reconstructed from anywhere else.
class BackupService {
  static const dbEntryName = 'db.json';
  static const attachmentDir = 'attachments';

  final AppDatabase _db;
  final AttachmentFileStore _files;

  /// Web has no durable local store: bodies cannot be written back, so the
  /// restored rows stay fileless and fetch on first open.
  final bool localFiles;

  BackupService(this._db, {AttachmentFileStore? files, bool? localFiles})
    : _files = files ?? AttachmentFileStore(),
      localFiles = localFiles ?? !kIsWeb;

  /// Zip entry holding [fileName]'s bytes. Derived from the row rather than
  /// stored in `db.json` so restore recomputes it instead of trusting a
  /// path (absolute paths from another device mean nothing here).
  static String attachmentEntryName({
    required int id,
    String? syncId,
    required String fileName,
  }) => '$attachmentDir/${syncId ?? 'local$id'}_${sanitizeFileName(fileName)}';

  /// Exports all tables to a structured map.
  Future<Map<String, dynamic>> exportData() async {
    final calendars = await _db.select(_db.calendars).get();
    final events = await _db.select(_db.events).get();
    final todos = await _db.select(_db.todos).get();
    final reminders = await _db.select(_db.reminders).get();
    final tags = await _db.select(_db.tags).get();
    final spaces = await _db.select(_db.spaces).get();
    final eventTags = await _db.select(_db.eventTags).get();
    final todoTags = await _db.select(_db.todoTags).get();
    final attachments = await _db.select(_db.attachments).get();
    final allocations = await _db.select(_db.taskAllocations).get();
    final instances = await _db.select(_db.taskInstanceStates).get();
    final agentRuns = await _db.select(_db.agentRuns).get();
    final templates = await _db.select(_db.todoTemplates).get();

    return {
      'version': 2,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'spaces': spaces
          .map(
            (sp) => {
              'id': sp.id,
              'slug': sp.slug,
              'name': sp.name,
              'description': sp.description,
              'kind': sp.kind,
              'color': sp.color,
              'sortOrder': sp.sortOrder,
              'createdAt': sp.createdAt.toUtc().toIso8601String(),
              'updatedAt': sp.updatedAt.toUtc().toIso8601String(),
              'deletedAt': sp.deletedAt?.toUtc().toIso8601String(),
              'syncId': sp.syncId,
            },
          )
          .toList(),
      'calendars': calendars
          .map(
            (c) => {
              'id': c.id,
              'name': c.name,
              'color': c.color,
              'timezone': c.timezone,
              'isActive': c.isActive,
              'sortOrder': c.sortOrder,
              // The Default Calendar is user configuration; losing it on
              // restore silently re-points every default write.
              'isDefault': c.isDefault,
              'syncId': c.syncId,
            },
          )
          .toList(),
      'events': events
          .map(
            (e) => {
              'id': e.id,
              'calendarId': e.calendarId,
              'summary': e.summary,
              'description': e.description,
              'startDt': e.isAllDay
                  ? civilDateIsoOf(e.startDt)
                  : e.startDt.toUtc().toIso8601String(),
              'endDt': e.isAllDay
                  ? civilDateIsoOf(e.endDt)
                  : e.endDt.toUtc().toIso8601String(),
              'isAllDay': e.isAllDay,
              'location': e.location,
              'rrule': e.rrule,
              'exdates': e.exdates,
              'deletedAt': e.deletedAt?.toUtc().toIso8601String(),
              'syncId': e.syncId,
              'icsUid': e.icsUid,
            },
          )
          .toList(),
      'todos': todos
          .map(
            (t) => {
              'id': t.id,
              'calendarId': t.calendarId,
              'summary': t.summary,
              'description': t.description,
              'dueDate': t.dueDate == null
                  ? null
                  : (dueHasClock(t.dueDate, explicit: t.dueHasTime)
                        ? t.dueDate!.toUtc().toIso8601String()
                        : civilDateIsoOf(t.dueDate)),
              'startDate': t.startDate?.toUtc().toIso8601String(),
              'status': t.status,
              'completedAt': t.completedAt?.toUtc().toIso8601String(),
              'priority': t.priority,
              'parentId': t.parentId,
              // A todo's recurrence is one unit: the RRULE, the anchor it
              // counts from, and the legacy state that says whether it has
              // been reconciled yet. Dropping any of them turns a weekly
              // todo into a one-off on restore.
              'rrule': t.rrule,
              'recurrenceAnchorSource': t.recurrenceAnchorSource,
              'recurrenceValueType': t.recurrenceValueType,
              'recurrenceAnchorValue': t.recurrenceAnchorValue,
              'recurrenceTimeZone': t.recurrenceTimeZone,
              'recurrenceRule': t.recurrenceRule,
              'recurrenceLegacyState': t.recurrenceLegacyState,
              'recurrenceEvidence': t.recurrenceEvidence,
              'recurrenceRevision': t.recurrenceRevision,
              'percentComplete': t.percentComplete,
              'effortMinutes': t.effortMinutes,
              'dueHasTime': t.dueHasTime,
              'completionReversibleUntil': t.completionReversibleUntil
                  ?.toUtc()
                  .toIso8601String(),
              'sortOrder': t.sortOrder,
              'spaceId': t.spaceId,
              'createdBy': t.createdBy,
              'lastModifiedBy': t.lastModifiedBy,
              // R9.1 §53: AI autonomy judgement and its one-line reason.
              'aiAutonomy': t.aiAutonomy,
              'aiAutonomyReason': t.aiAutonomyReason,
              // Agent polling lease hot fields.
              'claimedByAgent': t.claimedByAgent,
              'claimedByModel': t.claimedByModel,
              'claimToken': t.claimToken,
              'claimedAt': t.claimedAt?.toUtc().toIso8601String(),
              'claimExpiresAt': t.claimExpiresAt?.toUtc().toIso8601String(),
              'deletedAt': t.deletedAt?.toUtc().toIso8601String(),
              'syncId': t.syncId,
              'icsUid': t.icsUid,
            },
          )
          .toList(),
      'reminders': reminders
          .map(
            (r) => {
              'id': r.id,
              'parentType': r.parentType,
              'parentId': r.parentId,
              'triggerTime': r.triggerTime.toUtc().toIso8601String(),
              'offsetSeconds': r.offsetSeconds,
              'isTriggered': r.isTriggered,
              'syncId': r.syncId,
              'parentSyncId': r.parentSyncId,
            },
          )
          .toList(),
      'tags': tags
          .map(
            (tg) => {
              'id': tg.id,
              'name': tg.name,
              'color': tg.color,
              'syncId': tg.syncId,
            },
          )
          .toList(),
      'eventTags': eventTags
          .map(
            (et) => {
              'eventId': et.eventId,
              'tagId': et.tagId,
              'syncId': et.syncId,
            },
          )
          .toList(),
      'todoTags': todoTags
          .map(
            (tt) => {
              'todoId': tt.todoId,
              'tagId': tt.tagId,
              'syncId': tt.syncId,
            },
          )
          .toList(),
      'attachments': attachments
          .map(
            (a) => {
              'id': a.id,
              'parentType': a.parentType,
              'parentId': a.parentId,
              'filePath': a.filePath,
              'fileName': a.fileName,
              'fileSize': a.fileSize,
              'mimeType': a.mimeType,
              'syncId': a.syncId,
              'parentSyncId': a.parentSyncId,
              'serverFileRef': a.serverFileRef,
            },
          )
          .toList(),
      // §19.3: planning is user data, not a projection. A backup without the
      // allocations and per-occurrence completions restores a calendar whose
      // time blocks have vanished and a series whose instances read as open.
      'taskAllocations': allocations
          .map(
            (a) => {
              'id': a.id,
              'todoId': a.todoId,
              'todoSyncId': a.todoSyncId,
              'occurrenceId': a.occurrenceId,
              'startAt': a.startAt.toUtc().toIso8601String(),
              'endAt': a.endAt.toUtc().toIso8601String(),
              'state': a.state,
              'createdBy': a.createdBy,
              'lastModifiedBy': a.lastModifiedBy,
              'syncId': a.syncId,
            },
          )
          .toList(),
      'taskInstanceStates': instances
          .map(
            (i) => {
              'id': i.id,
              'syncId': i.syncId,
              'todoSyncId': i.todoSyncId,
              'todoId': i.todoId,
              'occurrenceId': i.occurrenceId,
              'status': i.status,
              'completedAt': i.completedAt?.toUtc().toIso8601String(),
              'updatedAt': i.updatedAt.toUtc().toIso8601String(),
            },
          )
          .toList(),
      'agentRuns': agentRuns
          .map(
            (r) => {
              'id': r.id,
              'syncId': r.syncId,
              'todoSyncId': r.todoSyncId,
              'todoId': r.todoId,
              'claimToken': r.claimToken,
              'agentName': r.agentName,
              'modelId': r.modelId,
              'spaceId': r.spaceId,
              'tagsJson': r.tagsJson,
              'effortMinutesSnapshot': r.effortMinutesSnapshot,
              'actualMinutes': r.actualMinutes,
              'status': r.status,
              'outcomeNotes': r.outcomeNotes,
              'startedAt': r.startedAt.toUtc().toIso8601String(),
              'leaseExpiresAt': r.leaseExpiresAt.toUtc().toIso8601String(),
              'endedAt': r.endedAt?.toUtc().toIso8601String(),
              'updatedAt': r.updatedAt.toUtc().toIso8601String(),
            },
          )
          .toList(),
      // R12 #3: local-only to-do templates travel with the backup so the
      // same-device restore keeps them. Missing on older backups.
      'todoTemplates': templates
          .map(
            (tpl) => {
              'id': tpl.id,
              'title': tpl.title,
              'notes': tpl.notes,
              'priority': tpl.priority,
              'effortMinutes': tpl.effortMinutes,
              'calendarId': tpl.calendarId,
              'tagsJson': tpl.tagsJson,
              'subtasksJson': tpl.subtasksJson,
              'sortOrder': tpl.sortOrder,
              'createdAt': tpl.createdAt.toUtc().toIso8601String(),
              'updatedAt': tpl.updatedAt.toUtc().toIso8601String(),
              'deletedAt': tpl.deletedAt?.toUtc().toIso8601String(),
            },
          )
          .toList(),
    };
  }

  /// A human summary of what a package holds, read without writing anything.
  ///
  /// §19.3: restoring is validate → summary → confirm → restore → result. The
  /// summary is why the confirm can be an informed question, and why the UI
  /// cannot call a package "complete" when it was written before planning and
  /// instance state existed.
  static List<Map<String, dynamic>> _rows(
    Map<String, dynamic> data,
    String key,
  ) {
    final raw = data[key];
    if (raw == null) return const <Map<String, dynamic>>[];
    if (raw is! List) {
      throw FormatException('backup field "$key" must be a list');
    }
    final result = <Map<String, dynamic>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw FormatException('backup field "$key"[$i] must be an object');
      }
      result.add(
        item is Map<String, dynamic> ? item : Map<String, dynamic>.from(item),
      );
    }
    return result;
  }

  static int _reqInt(Map<String, dynamic> row, String table, String key) {
    final value = row[key];
    if (value is int) return value;
    throw FormatException('backup $table.$key must be an integer');
  }

  static int? _optInt(Map<String, dynamic> row, String table, String key) {
    final value = row[key];
    if (value == null) return null;
    if (value is int) return value;
    throw FormatException('backup $table.$key must be an integer');
  }

  static String _reqString(
    Map<String, dynamic> row,
    String table,
    String key,
  ) {
    final value = row[key];
    if (value is String) return value;
    throw FormatException('backup $table.$key must be a string');
  }

  static String? _optString(
    Map<String, dynamic> row,
    String table,
    String key,
  ) {
    final value = row[key];
    if (value == null) return null;
    if (value is String) return value;
    throw FormatException('backup $table.$key must be a string');
  }

  static bool? _optBool(Map<String, dynamic> row, String table, String key) {
    final value = row[key];
    if (value == null) return null;
    if (value is bool) return value;
    throw FormatException('backup $table.$key must be a boolean');
  }

  static DateTime _reqDateTime(
    Map<String, dynamic> row,
    String table,
    String key,
  ) {
    final raw = _reqString(row, table, key);
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw FormatException('backup $table.$key is not a valid ISO-8601 date');
    }
    return parsed.toUtc();
  }

  static DateTime? _optDateTime(
    Map<String, dynamic> row,
    String table,
    String key,
  ) {
    final raw = _optString(row, table, key);
    if (raw == null) return null;
    final parsed = DateTime.tryParse(raw);
    if (parsed == null) {
      throw FormatException('backup $table.$key is not a valid ISO-8601 date');
    }
    return parsed.toUtc();
  }

  static BackupSummary inspect(Map<String, dynamic> data) {
    int count(String key) => _rows(data, key).length;
    bool isDeleted(Map<String, dynamic> row) => row['deletedAt'] != null;
    final version = _optInt(data, 'backup', 'version') ?? 1;
    final exportedAtRaw = _optString(data, 'backup', 'exportedAt');
    final todos = _rows(data, 'todos');
    final events = _rows(data, 'events');
    final trashedTodos = todos.where(isDeleted).length;
    final trashedEvents = events.where(isDeleted).length;
    final unfinishedTodos = todos
        .where(
          (t) =>
              !isDeleted(t) &&
              t['status'] != 'COMPLETED' &&
              t['status'] != 'CANCELLED',
        )
        .length;
    return BackupSummary(
      version: version,
      exportedAt: DateTime.tryParse(exportedAtRaw ?? '')?.toLocal(),
      calendars: count('calendars'),
      events: events.length,
      todos: todos.length,
      tags: count('tags'),
      reminders: count('reminders'),
      attachments: count('attachments'),
      allocations: count('taskAllocations'),
      instanceStates: count('taskInstanceStates'),
      templates: count('todoTemplates'),
      unfinishedTodos: unfinishedTodos,
      trashedTodos: trashedTodos,
      trashItems: trashedTodos + trashedEvents,
    );
  }

  /// Reads and validates a package: the zip and its JSON must be readable,
  /// and the payload must be a backup object.
  Future<({BackupSummary summary, List<int> bytes})> inspectZip(
    List<int> bytes,
  ) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    final entry = archive.findFile(dbEntryName);
    final raw = entry?.readBytes();
    if (raw == null) {
      throw const FormatException('backup is missing $dbEntryName');
    }
    final dynamic decoded = jsonDecode(utf8.decode(raw));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid backup JSON payload');
    }
    return (summary: inspect(decoded), bytes: bytes);
  }

  /// Exports all data directly to a formatted JSON string.
  Future<String> exportJson() async {
    final map = await exportData();
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  /// The full package: database plus every attachment body this device
  /// still holds. A row whose file is already gone is exported without
  /// bytes — restore leaves it fileless and the first open re-fetches it
  /// from the server, which is strictly better than failing the export.
  Future<Uint8List> exportZip() async {
    final archive = Archive();
    final json = utf8.encode(await exportJson());
    archive.addFile(ArchiveFile(dbEntryName, json.length, json));
    final attachments = await _db.select(_db.attachments).get();
    for (final a in attachments) {
      final local = await _files.readOwned(a.filePath);
      if (local == null) continue;
      final bytes = local.bytes;
      archive.addFile(
        ArchiveFile(
          attachmentEntryName(id: a.id, syncId: a.syncId, fileName: a.fileName),
          bytes.length,
          bytes,
        ),
      );
    }
    return ZipEncoder().encodeBytes(archive);
  }

  /// Restores a package produced by [exportZip], writing the attachment
  /// bodies back to local storage and repointing their rows at the files.
  Future<void> restoreZip(List<int> bytes) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    final entry = archive.findFile(dbEntryName);
    final raw = entry?.readBytes();
    if (raw == null) {
      throw const FormatException('backup is missing $dbEntryName');
    }
    final dynamic decoded = jsonDecode(utf8.decode(raw));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid backup JSON payload');
    }
    await restoreData(decoded, archive: archive);
  }

  /// Restores database state from a backup JSON string or decoded map.
  Future<void> restoreFromJson(String jsonString) async {
    final dynamic decoded = jsonDecode(jsonString);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid backup JSON payload');
    }
    await restoreData(decoded);
  }

  /// Restores data from a parsed backup map inside a single transaction.
  ///
  /// With [archive] the attachment bodies in it are written back and each
  /// row is repointed at the restored file; without it (JSON-only backup)
  /// rows keep a path only when that file still exists on this device.
  /// Restores data from a parsed backup map inside a single transaction.
  ///
  /// §19.3: a backup ID is a local row id from *another* database. Writing it
  /// verbatim (`insertOnConflictUpdate`) could overwrite an unrelated local
  /// row on another device and leave every relation pointing at the wrong
  /// object. Restore therefore resolves each row by its stable `syncId`
  /// first, keeps the backup id only when it is free here, and otherwise lets
  /// the database assign a new one. References travel through explicit id maps
  /// so Calendar, Todo/Event, parent-child, Tag, Reminder, Attachment,
  /// TaskAllocation and TaskInstanceState all land on the rows that were
  /// actually written.
  ///
  /// Rows without a `syncId` have no cross-device identity. They are inserted
  /// as new rows when their old id is occupied rather than guessed to be the
  /// same record — safety over a silent overwrite, even at the cost of a
  /// duplicate if the same local-only database restores onto itself.
  ///
  /// With [archive] the attachment bodies in it are written back and each
  /// row is repointed at the restored file; without it (JSON-only backup)
  /// rows keep a path only when that file still exists on this device.
  Future<void> restoreData(
    Map<String, dynamic> data, {
    Archive? archive,
  }) async {
    // Pause automatic system-calendar mirroring during restore and trigger a
    // single merged reconcile only after the transaction commits.
    final gate = SystemCalendarSyncGate.of(_db);
    await gate.runPaused(() async {
      // Attachment bodies are staged to temporary files during the
      // transaction and renamed into place only after it commits. A rollback
      // therefore leaves neither rows nor orphan files behind.
      final stagedFiles = <_StagedAttachment>[];
      try {
      await _db.transaction(() async {
      List<Map<String, dynamic>> rows(String key) => _rows(data, key);

      // ---------------------------------------------------------------- ids
      final localCalendars = await _db.select(_db.calendars).get();
      final localTags = await _db.select(_db.tags).get();
      final localSpaces = await _db.select(_db.spaces).get();
      final localEvents = await _db.select(_db.events).get();
      final localTodos = await _db.select(_db.todos).get();
      final localReminders = await _db.select(_db.reminders).get();
      final localAttachments = await _db.select(_db.attachments).get();
      final localAllocations = await _db.select(_db.taskAllocations).get();
      final localInstances = await _db.select(_db.taskInstanceStates).get();
      final localAgentRuns = await _db.select(_db.agentRuns).get();
      final localTemplates = await _db.select(_db.todoTemplates).get();
      final localEventTags = await _db.select(_db.eventTags).get();
      final localTodoTags = await _db.select(_db.todoTags).get();
      final localSyncOutbox = await _db.select(_db.syncOutbox).get();
      final localSystemCalendarLinks = await _db
          .select(_db.systemCalendarLinks)
          .get();
      final localImportCheckpoints = await _db
          .select(_db.importCheckpoints)
          .get();
      final seedCalendar = _unusedSeedCalendar(
        calendars: localCalendars,
        spaces: localSpaces,
        events: localEvents,
        todos: localTodos,
        tags: localTags,
        eventTags: localEventTags,
        todoTags: localTodoTags,
        reminders: localReminders,
        attachments: localAttachments,
        allocations: localAllocations,
        instances: localInstances,
        agentRuns: localAgentRuns,
        templates: localTemplates,
        syncOutbox: localSyncOutbox,
        systemCalendarLinks: localSystemCalendarLinks,
        importCheckpoints: localImportCheckpoints,
      );

      Map<String, int> bySync<T>(
        List<T> items,
        int Function(T) idOf,
        String? Function(T) syncOf,
      ) {
        final map = <String, int>{};
        for (final item in items) {
          final sync = syncOf(item);
          if (sync != null && sync.isNotEmpty) map[sync] = idOf(item);
        }
        return map;
      }

      final calendarBySync = bySync(
        localCalendars,
        (row) => row.id,
        (row) => row.syncId,
      );
      final tagBySync = bySync(localTags, (row) => row.id, (row) => row.syncId);
      final eventBySync = bySync(
        localEvents,
        (row) => row.id,
        (row) => row.syncId,
      );
      final todoBySync = bySync(
        localTodos,
        (row) => row.id,
        (row) => row.syncId,
      );
      final reminderBySync = bySync(
        localReminders,
        (row) => row.id,
        (row) => row.syncId,
      );
      final attachmentBySync = bySync(
        localAttachments,
        (row) => row.id,
        (row) => row.syncId,
      );
      final allocationBySync = bySync(
        localAllocations,
        (row) => row.id,
        (row) => row.syncId,
      );
      final instanceBySync = bySync(
        localInstances,
        (row) => row.id,
        (row) => row.syncId,
      );
      final agentRunBySync = bySync(
        localAgentRuns,
        (row) => row.id,
        (row) => row.syncId,
      );
      final instanceByKey = <String, int>{
        for (final row in localInstances)
          '${row.todoSyncId}\u0000${row.occurrenceId}': row.id,
      };

      final spaceById = {for (final row in localSpaces) row.id: row};
      final spaceBySlug = {for (final row in localSpaces) row.slug: row};
      final spaceBySync = bySync(
        localSpaces,
        (row) => row.id,
        (row) => row.syncId,
      );
      final spaceIds = {for (final row in localSpaces) row.id};
      final knownSpaceSlugs = {for (final row in localSpaces) row.slug};
      final calendarById = {for (final row in localCalendars) row.id: row};
      final calendarIds = {for (final row in localCalendars) row.id};
      final tagIds = {for (final row in localTags) row.id};
      final eventIds = {for (final row in localEvents) row.id};
      final todoIds = {for (final row in localTodos) row.id};
      final reminderIds = {for (final row in localReminders) row.id};
      final attachmentIds = {for (final row in localAttachments) row.id};
      final allocationIds = {for (final row in localAllocations) row.id};
      final instanceIds = {for (final row in localInstances) row.id};
      final agentRunIds = {for (final row in localAgentRuns) row.id};
      final templateIds = {for (final row in localTemplates) row.id};

      final calendarMap = <int, int>{};
      final tagMap = <int, int>{};
      final eventMap = <int, int>{};
      final todoMap = <int, int>{};

      // --------------------------------------------------------------- spaces
      for (final sp in rows('spaces')) {
        final rawSlug = sp['slug'];
        final slug = rawSlug is String ? normalizeSpaceSlug(rawSlug) : null;
        if (slug == null || isBuiltInSpaceSlug(slug)) continue;
        final backupId = _optInt(sp, 'spaces', 'id');
        final syncId = _optString(sp, 'spaces', 'syncId');
        final now = DateTime.now();
        final name = _optString(sp, 'spaces', 'name')?.trim();
        final companion = SpacesCompanion(
          slug: Value(slug),
          name: Value(name == null || name.isEmpty ? slug : name),
          description: Value(_optString(sp, 'spaces', 'description')),
          kind: const Value('project'),
          color: Value(_optString(sp, 'spaces', 'color') ?? '#5F7183'),
          sortOrder: Value(_optInt(sp, 'spaces', 'sortOrder') ?? 2),
          createdAt: Value(
            DateTime.tryParse(_optString(sp, 'spaces', 'createdAt') ?? '')
                    ?.toUtc() ??
                now,
          ),
          updatedAt: Value(
            DateTime.tryParse(_optString(sp, 'spaces', 'updatedAt') ?? '')
                    ?.toUtc() ??
                now,
          ),
          deletedAt: Value(
            DateTime.tryParse(_optString(sp, 'spaces', 'deletedAt') ?? '')
                ?.toUtc(),
          ),
          syncId: Value(syncId),
        );
        final match =
            spaceBySlug[slug]?.id ??
            (syncId == null || syncId.isEmpty ? null : spaceBySync[syncId]);
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.spaces,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (backupId != null && spaceIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.spaces)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.spaces).insert(companion);
          spaceIds.add(targetId);
        }
        spaceById[targetId] = (await (_db.select(
          _db.spaces,
        )..where((row) => row.id.equals(targetId))).getSingle());
        spaceBySlug[slug] = spaceById[targetId]!;
        if (syncId != null && syncId.isNotEmpty) spaceBySync[syncId] = targetId;
        knownSpaceSlugs.add(slug);
      }

      // ----------------------------------------------------------- calendars
      final backupCalendars = rows('calendars');
      final explicitDefaultIndices = <int>[
        for (var i = 0; i < backupCalendars.length; i++)
          if (backupCalendars[i]['isDefault'] == true) i,
      ];
      final hasExplicitBackupDefault = explicitDefaultIndices.isNotEmpty;
      final hasLocalDefault = localCalendars.any((c) => c.isDefault);
      final canReuseSeedCalendar = seedCalendar != null;

      int? fallbackDefaultIndex() {
        if (backupCalendars.isEmpty) return null;
        var bestIndex = 0;
        var bestSort =
            _optInt(backupCalendars[0], 'calendars', 'sortOrder') ?? 0;
        for (var i = 1; i < backupCalendars.length; i++) {
          final sort =
              _optInt(backupCalendars[i], 'calendars', 'sortOrder') ?? 0;
          if (sort < bestSort) {
            bestSort = sort;
            bestIndex = i;
          }
        }
        return bestIndex;
      }

      // Resolve which backup row should hold isDefault=true:
      // 1. Prefer the backup's explicit default (last one if a malformed
      //    backup marks multiple rows true, leaving strictly one default).
      // 2. Otherwise, when restoring into an unused seed database or a target
      //    with no default, promote the single calendar or lowest sortOrder.
      // 3. Otherwise, preserve the target database's existing default.
      final targetDefaultIndex = hasExplicitBackupDefault
          ? explicitDefaultIndices.last
          : (backupCalendars.isNotEmpty &&
                    (canReuseSeedCalendar || !hasLocalDefault)
                ? (backupCalendars.length == 1 ? 0 : fallbackDefaultIndex())
                : null);

      // A backup's Default Calendar is user configuration. If it carries one,
      // clear existing local flags so only the restored default remains.
      if (hasExplicitBackupDefault && backupCalendars.isNotEmpty) {
        await (_db.update(_db.calendars)
              ..where((c) => c.isDefault.equals(true)))
            .write(const CalendarsCompanion(isDefault: Value(false)));
      }

      int? legacyMatchIdFor(Map<String, dynamic> c) {
        final backupId = _reqInt(c, 'calendars', 'id');
        final syncId = _optString(c, 'calendars', 'syncId');
        if (syncId != null) return null;
        // Legacy local-only calendars have no syncId. Recognising an
        // unedited same-id match by identity fields avoids a duplicate without
        // treating two unrelated same-id calendars as one.
        final local = calendarById[backupId];
        if (local == null || local.syncId != null) return null;
        final color = _optString(c, 'calendars', 'color') ?? '#2563EB';
        final timezone = _optString(c, 'calendars', 'timezone') ?? 'UTC';
        return local.name == c['name'] &&
                local.color == color &&
                local.timezone == timezone
            ? local.id
            : null;
      }

      // Only reuse the seeded placeholder row when the entire target database
      // is confirmed brand-new, unused, and unreferenced. Never delete or
      // overwrite a user calendar by name.
      int? seedReuseIndex;
      if (canReuseSeedCalendar && backupCalendars.isNotEmpty) {
        final existingLegacyMatchIndex = backupCalendars.indexWhere(
          (c) => legacyMatchIdFor(c) == seedCalendar.id,
        );
        seedReuseIndex = existingLegacyMatchIndex >= 0
            ? existingLegacyMatchIndex
            : (targetDefaultIndex ?? fallbackDefaultIndex());
      }

      for (var i = 0; i < backupCalendars.length; i++) {
        final c = backupCalendars[i];
        final backupId = _reqInt(c, 'calendars', 'id');
        final syncId = _optString(c, 'calendars', 'syncId');
        final match = i == seedReuseIndex && seedCalendar != null
            ? seedCalendar.id
            : (syncId == null ? legacyMatchIdFor(c) : calendarBySync[syncId]);
        final matchedLocal = match == null ? null : calendarById[match];
        final isDefault = targetDefaultIndex != null
            ? i == targetDefaultIndex
            : (matchedLocal?.isDefault ?? false);
        final companion = CalendarsCompanion(
          name: Value(_reqString(c, 'calendars', 'name')),
          color: Value(_optString(c, 'calendars', 'color') ?? '#2563EB'),
          timezone: Value(_optString(c, 'calendars', 'timezone') ?? 'UTC'),
          isActive: Value(_optBool(c, 'calendars', 'isActive') ?? true),
          sortOrder: Value(_optInt(c, 'calendars', 'sortOrder') ?? 0),
          isDefault: Value(isDefault),
          syncId: Value(syncId),
        );
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.calendars,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (calendarIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.calendars)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.calendars).insert(companion);
          calendarIds.add(targetId);
        }
        calendarMap[backupId] = targetId;
      }

      // ---------------------------------------------------------------- tags
      for (final tg in rows('tags')) {
        final backupId = _reqInt(tg, 'tags', 'id');
        final syncId = _optString(tg, 'tags', 'syncId');
        final companion = TagsCompanion(
          name: Value(_reqString(tg, 'tags', 'name')),
          color: Value(_optString(tg, 'tags', 'color') ?? '#6B7280'),
          syncId: Value(syncId),
        );
        final match = syncId == null ? null : tagBySync[syncId];
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.tags,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (tagIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.tags)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.tags).insert(companion);
          tagIds.add(targetId);
        }
        tagMap[backupId] = targetId;
      }

      // -------------------------------------------------------------- events
      for (final e in rows('events')) {
        final backupId = _reqInt(e, 'events', 'id');
        final mappedCalendar = calendarMap[_reqInt(e, 'events', 'calendarId')];
        if (mappedCalendar == null) continue;
        final syncId = _optString(e, 'events', 'syncId');
        final isAllDay = _optBool(e, 'events', 'isAllDay') ?? false;
        final rawStart = _reqDateTime(e, 'events', 'startDt');
        final rawEnd = _reqDateTime(e, 'events', 'endDt');
        final companion = EventsCompanion(
          calendarId: Value(mappedCalendar),
          summary: Value(_reqString(e, 'events', 'summary')),
          description: Value(_optString(e, 'events', 'description')),
          startDt: Value(isAllDay ? civilDateFromInstant(rawStart)! : rawStart),
          endDt: Value(isAllDay ? civilDateFromInstant(rawEnd)! : rawEnd),
          isAllDay: Value(isAllDay),
          location: Value(_optString(e, 'events', 'location')),
          rrule: Value(_optString(e, 'events', 'rrule')),
          // Excluding one occurrence is a user decision about the series;
          // a backup that drops it resurrects the occurrence on restore.
          exdates: Value(_optString(e, 'events', 'exdates')),
          deletedAt: Value(_optDateTime(e, 'events', 'deletedAt')),
          syncId: Value(syncId),
          icsUid: Value(_optString(e, 'events', 'icsUid')),
        );
        final match = syncId == null ? null : eventBySync[syncId];
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.events,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (eventIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.events)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.events).insert(companion);
          eventIds.add(targetId);
        }
        eventMap[backupId] = targetId;
      }

      // --------------------------------------------------------------- todos
      final pendingParents = <(int, int)>[];
      for (final t in rows('todos')) {
        final backupId = _reqInt(t, 'todos', 'id');
        final mappedCalendar = calendarMap[_reqInt(t, 'todos', 'calendarId')];
        if (mappedCalendar == null) continue;
        final syncId = _optString(t, 'todos', 'syncId');
        // R9.1 §53: read-boundary tolerant; an unjudged task has no reason,
        // and older backups without the keys restore as null.
        final aiAutonomy = normalizeAiAutonomyRead(t['aiAutonomy']);
        final aiAutonomyReason = aiAutonomy == null
            ? null
            : normalizeAiAutonomyReasonRead(t['aiAutonomyReason']);
        final dueHasTime = _optBool(t, 'todos', 'dueHasTime');
        final rawDue = _optDateTime(t, 'todos', 'dueDate');
        final resolvedDue = resolveDueFromWire(rawDue, explicit: dueHasTime);
        final companion = TodosCompanion(
          calendarId: Value(mappedCalendar),
          summary: Value(_reqString(t, 'todos', 'summary')),
          description: Value(_optString(t, 'todos', 'description')),
          dueDate: Value(resolvedDue),
          startDate: Value(_optDateTime(t, 'todos', 'startDate')),
          status: Value(_optString(t, 'todos', 'status') ?? 'NEEDS-ACTION'),
          completedAt: Value(_optDateTime(t, 'todos', 'completedAt')),
          priority: Value(_optInt(t, 'todos', 'priority') ?? 0),
          rrule: Value(_optString(t, 'todos', 'rrule')),
          recurrenceAnchorSource: Value(
            _optString(t, 'todos', 'recurrenceAnchorSource'),
          ),
          recurrenceValueType: Value(
            _optString(t, 'todos', 'recurrenceValueType'),
          ),
          recurrenceAnchorValue: Value(
            _optString(t, 'todos', 'recurrenceAnchorValue'),
          ),
          recurrenceTimeZone: Value(
            _optString(t, 'todos', 'recurrenceTimeZone'),
          ),
          recurrenceRule: Value(_optString(t, 'todos', 'recurrenceRule')),
          recurrenceLegacyState: Value(
            _optString(t, 'todos', 'recurrenceLegacyState'),
          ),
          recurrenceEvidence: Value(
            _optString(t, 'todos', 'recurrenceEvidence'),
          ),
          recurrenceRevision: Value(
            _optInt(t, 'todos', 'recurrenceRevision') ?? 0,
          ),
          percentComplete: Value(_optInt(t, 'todos', 'percentComplete') ?? 0),
          effortMinutes: Value(
            normalizeEffortMinutes(_optInt(t, 'todos', 'effortMinutes')),
          ),
          dueHasTime: Value(dueHasTime),
          completionReversibleUntil: Value(
            _optDateTime(t, 'todos', 'completionReversibleUntil'),
          ),
          sortOrder: Value(_optInt(t, 'todos', 'sortOrder') ?? 0),
          deletedAt: Value(_optDateTime(t, 'todos', 'deletedAt')),
          syncId: Value(syncId),
          icsUid: Value(_optString(t, 'todos', 'icsUid')),
          spaceId: Value(
            switch (t['spaceId']) {
              final String raw when knownSpaceSlugs.contains(raw) => raw,
              _ => personalSpaceSlug,
            },
          ),
          createdBy: Value(_optString(t, 'todos', 'createdBy') ?? 'human'),
          lastModifiedBy: Value(
            _optString(t, 'todos', 'lastModifiedBy') ?? 'human',
          ),
          aiAutonomy: Value(aiAutonomy),
          aiAutonomyReason: Value(aiAutonomyReason),
          claimedByAgent: Value(normalizeAgentNameRead(t['claimedByAgent'])),
          claimedByModel: Value(normalizeModelIdRead(t['claimedByModel'])),
          claimToken: Value(normalizeClaimTokenRead(t['claimToken'])),
          claimedAt: Value(_optDateTime(t, 'todos', 'claimedAt')),
          claimExpiresAt: Value(_optDateTime(t, 'todos', 'claimExpiresAt')),
          // Parent links are remapped after every todo exists.
          parentId: const Value(null),
        );
        final match = syncId == null ? null : todoBySync[syncId];
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.todos,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (todoIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.todos)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.todos).insert(companion);
          todoIds.add(targetId);
        }
        todoMap[backupId] = targetId;
        final parentId = _optInt(t, 'todos', 'parentId');
        if (parentId != null) pendingParents.add((targetId, parentId));
      }
      for (final (childId, oldParentId) in pendingParents) {
        final mappedParent = todoMap[oldParentId];
        if (mappedParent == null) continue;
        await (_db.update(_db.todos)..where((row) => row.id.equals(childId)))
            .write(TodosCompanion(parentId: Value(mappedParent)));
      }

      // ----------------------------------------------------------- reminders
      for (final r in rows('reminders')) {
        final backupId = _reqInt(r, 'reminders', 'id');
        final parentType = _reqString(r, 'reminders', 'parentType');
        final parentSyncId = _optString(r, 'reminders', 'parentSyncId');
        int? mappedParent;
        if (parentSyncId != null && parentSyncId.isNotEmpty) {
          mappedParent = parentType == 'event'
              ? eventBySync[parentSyncId]
              : todoBySync[parentSyncId];
        }
        mappedParent ??= parentType == 'event'
            ? eventMap[_reqInt(r, 'reminders', 'parentId')]
            : todoMap[_reqInt(r, 'reminders', 'parentId')];
        if (mappedParent == null) continue;
        final syncId = _optString(r, 'reminders', 'syncId');
        final companion = RemindersCompanion(
          parentType: Value(parentType),
          parentId: Value(mappedParent),
          triggerTime: Value(_reqDateTime(r, 'reminders', 'triggerTime')),
          offsetSeconds: Value(_optInt(r, 'reminders', 'offsetSeconds')),
          isTriggered: Value(_optBool(r, 'reminders', 'isTriggered') ?? false),
          syncId: Value(syncId),
          parentSyncId: Value(parentSyncId),
        );
        final match = syncId == null ? null : reminderBySync[syncId];
        if (match != null) {
          await (_db.update(
            _db.reminders,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (reminderIds.add(backupId)) {
          await _db
              .into(_db.reminders)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          final inserted = await _db.into(_db.reminders).insert(companion);
          reminderIds.add(inserted);
        }
      }

      // ---------------------------------------------------------- tag links
      for (final et in rows('eventTags')) {
        final eventId = eventMap[_reqInt(et, 'eventTags', 'eventId')];
        final tagId = tagMap[_reqInt(et, 'eventTags', 'tagId')];
        if (eventId == null || tagId == null) continue;
        await _db
            .into(_db.eventTags)
            .insertOnConflictUpdate(
              EventTagsCompanion(
                eventId: Value(eventId),
                tagId: Value(tagId),
                syncId: Value(_optString(et, 'eventTags', 'syncId')),
              ),
            );
      }
      for (final tt in rows('todoTags')) {
        final todoId = todoMap[_reqInt(tt, 'todoTags', 'todoId')];
        final tagId = tagMap[_reqInt(tt, 'todoTags', 'tagId')];
        if (todoId == null || tagId == null) continue;
        await _db
            .into(_db.todoTags)
            .insertOnConflictUpdate(
              TodoTagsCompanion(
                todoId: Value(todoId),
                tagId: Value(tagId),
                syncId: Value(_optString(tt, 'todoTags', 'syncId')),
              ),
            );
      }

      // ---------------------------------------------------- task allocations
      for (final a in rows('taskAllocations')) {
        final backupId = _reqInt(a, 'taskAllocations', 'id');
        final oldTodoId = _optInt(a, 'taskAllocations', 'todoId');
        final todoSyncId = _optString(a, 'taskAllocations', 'todoSyncId');
        final mappedTodo =
            (oldTodoId == null ? null : todoMap[oldTodoId]) ??
            ((todoSyncId != null && todoSyncId.isNotEmpty)
                ? todoBySync[todoSyncId]
                : null);
        final syncId = _optString(a, 'taskAllocations', 'syncId');
        final companion = TaskAllocationsCompanion(
          todoId: Value(mappedTodo),
          todoSyncId: Value(todoSyncId),
          occurrenceId: Value(_optString(a, 'taskAllocations', 'occurrenceId')),
          startAt: Value(_reqDateTime(a, 'taskAllocations', 'startAt')),
          endAt: Value(_reqDateTime(a, 'taskAllocations', 'endAt')),
          state: Value(_optString(a, 'taskAllocations', 'state') ?? 'active'),
          createdBy: Value(
            _optString(a, 'taskAllocations', 'createdBy') ?? 'human',
          ),
          lastModifiedBy: Value(
            _optString(a, 'taskAllocations', 'lastModifiedBy') ?? 'human',
          ),
          syncId: Value(syncId),
        );
        final match = syncId == null ? null : allocationBySync[syncId];
        if (match != null) {
          await (_db.update(
            _db.taskAllocations,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (allocationIds.add(backupId)) {
          await _db
              .into(_db.taskAllocations)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          final inserted = await _db
              .into(_db.taskAllocations)
              .insert(companion);
          allocationIds.add(inserted);
        }
      }

      // ------------------------------------------------ task instance states
      for (final i in rows('taskInstanceStates')) {
        final backupId = _reqInt(i, 'taskInstanceStates', 'id');
        final syncId = _reqString(i, 'taskInstanceStates', 'syncId');
        final todoSyncId = _reqString(i, 'taskInstanceStates', 'todoSyncId');
        final occurrenceId = _reqString(
          i,
          'taskInstanceStates',
          'occurrenceId',
        );
        final oldTodoId = _optInt(i, 'taskInstanceStates', 'todoId');
        final mappedTodo =
            (oldTodoId == null ? null : todoMap[oldTodoId]) ??
            todoBySync[todoSyncId];
        final companion = TaskInstanceStatesCompanion(
          syncId: Value(syncId),
          todoSyncId: Value(todoSyncId),
          todoId: Value(mappedTodo),
          occurrenceId: Value(occurrenceId),
          status: Value(
            _optString(i, 'taskInstanceStates', 'status') ?? 'completed',
          ),
          completedAt: Value(
            _optDateTime(i, 'taskInstanceStates', 'completedAt'),
          ),
          updatedAt: Value(_reqDateTime(i, 'taskInstanceStates', 'updatedAt')),
        );
        final match =
            instanceBySync[syncId] ??
            instanceByKey['$todoSyncId\u0000$occurrenceId'];
        if (match != null) {
          await (_db.update(
            _db.taskInstanceStates,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (instanceIds.add(backupId)) {
          await _db
              .into(_db.taskInstanceStates)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          final inserted = await _db
              .into(_db.taskInstanceStates)
              .insert(companion);
          instanceIds.add(inserted);
        }
      }

      // --------------------------------------------------------- agent runs
      for (final r in rows('agentRuns')) {
        final backupId = _optInt(r, 'agentRuns', 'id');
        final syncId = _optString(r, 'agentRuns', 'syncId');
        final todoSyncId = _optString(r, 'agentRuns', 'todoSyncId');
        final claimToken = normalizeClaimTokenRead(r['claimToken']);
        final agentName = normalizeAgentNameRead(r['agentName']);
        final status = agentRunStatusFromRead(r['status']);
        final startedAt = _optDateTime(r, 'agentRuns', 'startedAt');
        final leaseExpiresAt = _optDateTime(r, 'agentRuns', 'leaseExpiresAt');
        final updatedAt = _optDateTime(r, 'agentRuns', 'updatedAt');
        if (syncId == null ||
            syncId.isEmpty ||
            todoSyncId == null ||
            todoSyncId.isEmpty ||
            claimToken == null ||
            agentName == null ||
            status == null ||
            startedAt == null ||
            leaseExpiresAt == null ||
            updatedAt == null) {
          continue;
        }
        final oldTodoId = _optInt(r, 'agentRuns', 'todoId');
        final mappedTodo =
            (oldTodoId == null ? null : todoMap[oldTodoId]) ??
            todoBySync[todoSyncId];
        final rawSpace = _optString(r, 'agentRuns', 'spaceId')?.trim();
        final spaceId = (rawSpace == null || rawSpace.isEmpty)
            ? personalSpaceSlug
            : rawSpace;
        final companion = AgentRunsCompanion(
          syncId: Value(syncId),
          todoSyncId: Value(todoSyncId),
          todoId: Value(mappedTodo),
          claimToken: Value(claimToken),
          agentName: Value(agentName),
          modelId: Value(normalizeModelIdRead(r['modelId'])),
          spaceId: Value(spaceId),
          tagsJson: Value(_optString(r, 'agentRuns', 'tagsJson') ?? '[]'),
          effortMinutesSnapshot: Value(
            normalizeEffortMinutes(
              _optInt(r, 'agentRuns', 'effortMinutesSnapshot'),
            ),
          ),
          actualMinutes: Value(normalizeActualMinutesRead(r['actualMinutes'])),
          status: Value(status.wireName),
          outcomeNotes: Value(normalizeOutcomeNotesRead(r['outcomeNotes'])),
          startedAt: Value(startedAt),
          leaseExpiresAt: Value(leaseExpiresAt),
          endedAt: Value(_optDateTime(r, 'agentRuns', 'endedAt')),
          updatedAt: Value(updatedAt),
        );
        final match = agentRunBySync[syncId];
        if (match != null) {
          await (_db.update(
            _db.agentRuns,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (backupId != null && agentRunIds.add(backupId)) {
          await _db
              .into(_db.agentRuns)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          final inserted = await _db.into(_db.agentRuns).insert(companion);
          agentRunIds.add(inserted);
        }
      }

      // --------------------------------------------------------- templates
      // R12 #3: templates are local-only and have no syncId identity, so they
      // always restore as new rows, reusing the backup id only when it is free.
      final templateNow = DateTime.now().toUtc();
      for (final tpl in rows('todoTemplates')) {
        final title = (_optString(tpl, 'todoTemplates', 'title') ?? '').trim();
        if (title.isEmpty) continue;
        final rawCalendarId = tpl['calendarId'];
        final mappedCalendar = rawCalendarId is int
            ? calendarMap[rawCalendarId]
            : null;
        DateTime parseTime(Object? value) => value is String
            ? (DateTime.tryParse(value)?.toUtc() ?? templateNow)
            : templateNow;
        final companion = TodoTemplatesCompanion(
          title: Value(title),
          notes: Value(_optString(tpl, 'todoTemplates', 'notes')),
          priority: Value(_optInt(tpl, 'todoTemplates', 'priority') ?? 0),
          effortMinutes: Value(
            normalizeEffortMinutes(
              _optInt(tpl, 'todoTemplates', 'effortMinutes'),
            ),
          ),
          calendarId: Value(mappedCalendar),
          tagsJson: Value(
            _optString(tpl, 'todoTemplates', 'tagsJson') ?? '[]',
          ),
          subtasksJson: Value(
            _optString(tpl, 'todoTemplates', 'subtasksJson') ?? '[]',
          ),
          sortOrder: Value(_optInt(tpl, 'todoTemplates', 'sortOrder') ?? 0),
          createdAt: Value(parseTime(tpl['createdAt'])),
          updatedAt: Value(parseTime(tpl['updatedAt'])),
          deletedAt: Value(
            tpl['deletedAt'] == null ? null : parseTime(tpl['deletedAt']),
          ),
        );
        final backupId = tpl['id'];
        if (backupId is int && templateIds.add(backupId)) {
          await _db
              .into(_db.todoTemplates)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          final inserted = await _db
              .into(_db.todoTemplates)
              .insert(companion);
          templateIds.add(inserted);
        }
      }

      // ---------------------------------------------------------- attachments
      for (final a in rows('attachments')) {
        final backupId = _reqInt(a, 'attachments', 'id');
        final parentType = _reqString(a, 'attachments', 'parentType');
        final parentSyncId = _optString(a, 'attachments', 'parentSyncId');
        int? mappedParent;
        if (parentSyncId != null && parentSyncId.isNotEmpty) {
          mappedParent = parentType == 'event'
              ? eventBySync[parentSyncId]
              : todoBySync[parentSyncId];
        }
        mappedParent ??= parentType == 'event'
            ? eventMap[_reqInt(a, 'attachments', 'parentId')]
            : todoMap[_reqInt(a, 'attachments', 'parentId')];
        if (mappedParent == null) continue;
        final fileName = _reqString(a, 'attachments', 'fileName');
        final fileSize = _optInt(a, 'attachments', 'fileSize') ?? 0;
        final syncId = _optString(a, 'attachments', 'syncId');
        final companion = AttachmentsCompanion(
          parentType: Value(parentType),
          parentId: Value(mappedParent),
          filePath: const Value(''),
          fileName: Value(fileName),
          fileSize: Value(fileSize),
          mimeType: Value(_optString(a, 'attachments', 'mimeType')),
          syncId: Value(syncId),
          parentSyncId: Value(parentSyncId),
          serverFileRef: Value(_optString(a, 'attachments', 'serverFileRef')),
        );
        final match = syncId == null ? null : attachmentBySync[syncId];
        final int targetId;
        if (match != null) {
          targetId = match;
          await (_db.update(
            _db.attachments,
          )..where((row) => row.id.equals(match))).write(companion);
        } else if (attachmentIds.add(backupId)) {
          targetId = backupId;
          await _db
              .into(_db.attachments)
              .insert(companion.copyWith(id: Value(backupId)));
        } else {
          targetId = await _db.into(_db.attachments).insert(companion);
          attachmentIds.add(targetId);
        }
        // The body is keyed by the backup's identity, then written under this
        // device's row id so a remapped attachment still finds its bytes.
        final restored = await _restoreAttachmentFile(
          archive: archive,
          archiveId: backupId,
          storageId: targetId,
          syncId: syncId,
          fileName: fileName,
          recordedPath: _optString(a, 'attachments', 'filePath') ?? '',
          stagedFiles: stagedFiles,
        );
        await (_db.update(
          _db.attachments,
        )..where((row) => row.id.equals(targetId))).write(
          AttachmentsCompanion(
            filePath: Value(restored?.path ?? ''),
            fileSize: Value(restored?.size ?? fileSize),
          ),
        );
      }
    });
      } catch (_) {
        // The transaction rolled back the rows; temporary bodies must not
        // outlive it as files no row references.
        for (final staged in stagedFiles) {
          await _files.deleteStaged(staged.stagedPath);
        }
        rethrow;
      }
      // The rows are committed: move each staged body to its final path.
      for (final staged in stagedFiles) {
        try {
          await _files.commitStaged(
            stagedPath: staged.stagedPath,
            destination: staged.destination,
          );
        } catch (error) {
          await _files.deleteStaged(staged.stagedPath);
          debugPrint(
            'backup restore: attachment ${staged.rowId} not written: $error',
          );
          await (_db.update(
            _db.attachments,
          )..where((row) => row.id.equals(staged.rowId))).write(
            const AttachmentsCompanion(filePath: Value('')),
          );
        }
      }
      gate.markDirty();
    }, requestSyncOnComplete: false);
  }

  /// Returns the sole seeded placeholder calendar when [calendars] and every
  /// user/reference table match a brand-new database created by
  /// `AppDatabase.migration.onCreate`. Returns null if the database shows any
  /// sign of user activity or modification.
  static Calendar? _unusedSeedCalendar({
    required List<Calendar> calendars,
    required List<SpaceRecord> spaces,
    required List<Event> events,
    required List<Todo> todos,
    required List<Tag> tags,
    required List<EventTag> eventTags,
    required List<TodoTag> todoTags,
    required List<Reminder> reminders,
    required List<Attachment> attachments,
    required List<TaskAllocation> allocations,
    required List<TaskInstanceState> instances,
    required List<AgentRun> agentRuns,
    required List<TodoTemplate> templates,
    required List<SyncOutboxEntry> syncOutbox,
    required List<SystemCalendarLink> systemCalendarLinks,
    required List<ImportCheckpoint> importCheckpoints,
  }) {
    if (calendars.length != 1) return null;
    if (events.isNotEmpty ||
        todos.isNotEmpty ||
        tags.isNotEmpty ||
        eventTags.isNotEmpty ||
        todoTags.isNotEmpty ||
        reminders.isNotEmpty ||
        attachments.isNotEmpty ||
        allocations.isNotEmpty ||
        instances.isNotEmpty ||
        agentRuns.isNotEmpty ||
        templates.isNotEmpty ||
        syncOutbox.isNotEmpty ||
        systemCalendarLinks.isNotEmpty ||
        importCheckpoints.isNotEmpty) {
      return null;
    }
    if (spaces.any(
      (sp) =>
          !isBuiltInSpaceSlug(sp.slug) ||
          sp.syncId != null ||
          sp.deletedAt != null,
    )) {
      return null;
    }
    final seed = calendars.single;
    if (seed.name == 'Personal' &&
        seed.color == '#5F7183' &&
        seed.timezone == 'UTC' &&
        seed.isActive &&
        seed.sortOrder == 0 &&
        seed.isDefault &&
        seed.syncId == null &&
        seed.serverRev == 0 &&
        seed.lastSyncedAt == null) {
      return seed;
    }
    return null;
  }

  Future<({String path, int size})?> _restoreAttachmentFile({
    required Archive? archive,
    required int archiveId,
    required int storageId,
    required String? syncId,
    required String fileName,
    required String recordedPath,
    required List<_StagedAttachment> stagedFiles,
  }) async {
    final entry = archive?.findFile(
      attachmentEntryName(id: archiveId, syncId: syncId, fileName: fileName),
    );
    final bytes = entry?.readBytes();
    if (bytes != null) {
      if (!localFiles) return null;
      // Stage inside the transaction; the caller renames it to the
      // destination only after the transaction commits.
      final destination = await _files.destinationPath(
        key: attachmentFileKey(storageId),
        fileName: fileName,
      );
      final stagedPath = await _files.writeStaged(
        key: attachmentFileKey(storageId),
        fileName: fileName,
        bytes: bytes,
      );
      stagedFiles.add((
        stagedPath: stagedPath,
        destination: destination,
        rowId: storageId,
      ));
      return (path: destination, size: bytes.length);
    }
    // No body in the package: keep the recorded path only when this device
    // really has that file inside its own attachment store (same-device
    // restore). The recorded path is untrusted backup input — an absolute
    // path elsewhere or a `../` traversal is refused and yields null — and a
    // dangling path looks like a working attachment until the user opens it,
    // while an empty one reads as "fetch it from the server".
    final local = await _files.readOwned(recordedPath);
    if (local == null) return null;
    return (path: local.path, size: local.bytes.length);
  }
}

/// §19.3: what a package contains, as shown before a restore is confirmed.
///
/// [allocations] and [instanceStates] are listed explicitly rather than folded
/// into a single total: a package from before §23 reports zero of them, and
/// that is exactly the fact the confirm needs to surface.
class BackupSummary {
  const BackupSummary({
    required this.version,
    required this.exportedAt,
    required this.calendars,
    required this.events,
    required this.todos,
    required this.tags,
    required this.reminders,
    required this.attachments,
    required this.allocations,
    required this.instanceStates,
    required this.templates,
    required this.unfinishedTodos,
    this.trashedTodos = 0,
    required this.trashItems,
  });

  final int version;
  final DateTime? exportedAt;
  final int calendars;
  final int events;
  /// Total todo records present in the backup (including soft-deleted rows).
  final int todos;
  final int tags;
  final int reminders;
  final int attachments;
  final int allocations;
  final int instanceStates;
  final int templates;
  /// Active unfinished todos (`deletedAt == null` and status not
  /// `COMPLETED`/`CANCELLED`).
  final int unfinishedTodos;
  /// Soft-deleted todo records (`deletedAt != null`).
  final int trashedTodos;
  /// Total soft-deleted todo and event records.
  final int trashItems;

  /// True when the package carries the planning/instance tables at all.
  bool get coversPlanning => version >= 2;

  bool get isEmpty =>
      calendars == 0 &&
      events == 0 &&
      todos == 0 &&
      tags == 0 &&
      attachments == 0 &&
      allocations == 0 &&
      templates == 0;
}
