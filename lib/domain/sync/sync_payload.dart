import 'package:dayspark/data/local/database/app_database.dart';
import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:uuid/uuid.dart';

const Uuid _calendarUuid = Uuid();

// Payload ↔ row mapping for P2 sync scope (event + todo + TaskAllocation;
// tag, reminder and attachment payloads are P2.5). DateTimes travel as UTC
// ISO-8601 strings; drift stores the same instant as unix seconds.

String? isoOf(DateTime? dt) => dt?.toUtc().toIso8601String();

/// Keys of [current] whose values differ from the last-known server
/// payload — the dirty-field set a push op may carry. The server's
/// per-field LWW (server lww.dart) only honors keys the op SETS, so
/// sending the whole record would clobber fields this device never
/// edited (lost update on concurrent disjoint edits).
Map<String, dynamic> dirtyFields(
  Map<String, dynamic> current,
  Map<String, Object?> lastKnownServer,
) {
  final dirty = <String, dynamic>{};
  for (final field in current.entries) {
    if (!lastKnownServer.containsKey(field.key)) {
      // A key the last-known payload never carried (an older snapshot written
      // before the field existed) means "absent", which equals null: a new
      // nullable field must not look like a local edit just because the
      // snapshot predates it.
      if (field.value != null) dirty[field.key] = field.value;
      continue;
    }
    if (lastKnownServer[field.key] != field.value) {
      dirty[field.key] = field.value;
    }
  }
  if (dirty.keys.any(_isRecurrenceWireKey)) {
    for (final key in const [
      'recurrenceSpec',
      'recurrenceRevision',
      'recurrenceLegacyState',
    ]) {
      dirty[key] = current[key];
    }
  }
  return dirty;
}

bool _isRecurrenceWireKey(String key) =>
    key == 'recurrenceSpec' ||
    key == 'recurrenceRevision' ||
    key == 'recurrenceLegacyState';

DateTime? parseIso(Object? raw) {
  if (raw is! String) return null;
  return DateTime.tryParse(raw)?.toUtc();
}

Future<String> ensureCalendarSyncId(AppDatabase db, int calendarId) async {
  final cal = await (db.select(
    db.calendars,
  )..where((c) => c.id.equals(calendarId))).getSingleOrNull();
  if (cal != null && cal.syncId != null && cal.syncId!.isNotEmpty) {
    return cal.syncId!;
  }
  final newSyncId = _calendarUuid.v7();
  if (cal != null) {
    await (db.update(db.calendars)..where((c) => c.id.equals(calendarId)))
        .write(CalendarsCompanion(syncId: Value(newSyncId)));
  }
  return newSyncId;
}

void _ensureTimeZoneData() {
  if (!tz.timeZoneDatabase.isInitialized) {
    tzdata.initializeTimeZones();
  }
}

/// The device's pinned IANA wall-clock zone, carried on every event payload
/// as `timezone`. Falls back to `UTC` when the database is unavailable.
String localTimeZoneName() {
  try {
    _ensureTimeZoneData();
    return tz.local.name;
  } on Object {
    return 'UTC';
  }
}

/// Mirrors the server's `_resolveTimeZone`: a payload timezone is usable only
/// when it passes [IanaTimeZone.validateSyntax] and names a known location.
/// Missing, malformed or unknown values fall back to UTC on the server, so
/// clients treat them as "needs backfill".
bool isValidIanaTimeZone(Object? raw) {
  if (raw is! String) return false;
  final name = raw.trim();
  if (name.isEmpty) return false;
  try {
    IanaTimeZone.validateSyntax(name);
    _ensureTimeZoneData();
    tz.getLocation(name);
    return true;
  } on Object {
    return false;
  }
}

Future<Map<String, Object?>> eventToPayload(AppDatabase db, Event e) async {
  final calSyncId = await ensureCalendarSyncId(db, e.calendarId);
  return <String, Object?>{
    'calendarId': e.calendarId,
    'calendarSyncId': calSyncId,
    'summary': e.summary,
    'startDt': e.isAllDay ? civilDateIsoOf(e.startDt) : isoOf(e.startDt),
    'endDt': e.isAllDay ? civilDateIsoOf(e.endDt) : isoOf(e.endDt),
    'isAllDay': e.isAllDay,
    'description': e.description,
    'location': e.location,
    'rrule': e.rrule,
    'exdates': e.exdates,
    // The series wall-clock zone lets the server expand recurring events with
    // the same DST semantics as the client; startDt/endDt stay UTC instants.
    'timezone': localTimeZoneName(),
    // S-10: the ICS identity travels so the same imported item is recognised
    // on another device instead of being imported twice. Null for local rows.
    'icsUid': e.icsUid,
    'deletedAt': isoOf(e.deletedAt),
    'createdAt': isoOf(e.createdAt),
    'updatedAt': isoOf(e.updatedAt),
  };
}

Future<Map<String, Object?>> todoToPayload(AppDatabase db, Todo t) async {
  String? parentSyncId;
  final parentId = t.parentId;
  if (parentId != null) {
    final parent = await (db.select(
      db.todos,
    )..where((r) => r.id.equals(parentId))).getSingleOrNull();
    parentSyncId = parent?.syncId;
  }
  final calSyncId = await ensureCalendarSyncId(db, t.calendarId);
  // R9.1 §53: both keys always travel; a null judgement forces the reason
  // to null, and malformed local values read as "not judged".
  final aiAutonomy = normalizeAiAutonomyRead(t.aiAutonomy);
  return <String, Object?>{
    'calendarId': t.calendarId,
    'calendarSyncId': calSyncId,
    'summary': t.summary,
    'dueDate': t.dueDate == null
        ? null
        : (dueHasClock(t.dueDate, explicit: t.dueHasTime)
              ? isoOf(t.dueDate)
              : civilDateIsoOf(t.dueDate)),
    // R9.1 §23: the due kind travels with the deadline; without it a peer
    // device would re-derive date-only from the clock and lose it.
    'dueHasTime': t.dueHasTime,
    'startDate': isoOf(t.startDate),
    'priority': t.priority,
    'status': t.status,
    'description': t.description,
    'rrule': t.rrule,
    'completedAt': isoOf(t.completedAt),
    // Device-local by nature (a 5-second window); carried so a reopen on
    // another device in that window also restores the released plan.
    'completionReversibleUntil': isoOf(t.completionReversibleUntil),
    'percentComplete': t.percentComplete,
    // R9.1 §13.8: estimated effort in minutes; null means not estimated.
    'effortMinutes': normalizeEffortMinutes(t.effortMinutes),
    'deletedAt': isoOf(t.deletedAt),
    'createdAt': isoOf(t.createdAt),
    'updatedAt': isoOf(t.updatedAt),
    'sortOrder': t.sortOrder,
    // Local integer ids are device-scoped and cannot cross devices; the
    // parent travels as its sync UUID and is resolved back on apply.
    'parentSyncId': parentSyncId,
    // S-10: the ICS / import identity travels for cross-device dedup.
    'icsUid': t.icsUid,
    'spaceId': t.spaceId ?? personalSpaceSlug,
    'createdBy': t.createdBy ?? 'human',
    'lastModifiedBy': t.lastModifiedBy ?? 'human',
    // R9.1 §53: AI autonomy judgement and its one-line reason.
    'aiAutonomy': aiAutonomy,
    'aiAutonomyReason': aiAutonomy == null
        ? null
        : normalizeAiAutonomyReasonRead(t.aiAutonomyReason),
    // Agent polling lease hot fields (gated by SyncCapability.agentDispatchV1).
    'claimedByAgent': normalizeAgentNameRead(t.claimedByAgent),
    'claimedByModel': normalizeModelIdRead(t.claimedByModel),
    'claimToken': normalizeClaimTokenRead(t.claimToken),
    'claimedAt': isoOf(t.claimedAt),
    'claimExpiresAt': isoOf(t.claimExpiresAt),
    ...TodoRecurrence.fromTodo(t).toJson(),
  };
}

Map<String, Object?> taskAllocationToPayload(TaskAllocation allocation) =>
    <String, Object?>{
      'todoSyncId': allocation.todoSyncId,
      'occurrenceId': allocation.occurrenceId,
      'startAt': isoOf(allocation.startAt),
      'endAt': isoOf(allocation.endAt),
      'state': allocation.state,
      'createdAt': isoOf(allocation.createdAt),
      'updatedAt': isoOf(allocation.updatedAt),
      'createdBy': allocation.createdBy,
      'lastModifiedBy': allocation.lastModifiedBy,
    };

Map<String, Object?> taskInstanceStateToPayload(TaskInstanceState state) =>
    <String, Object?>{
      'todoSyncId': state.todoSyncId,
      'occurrenceId': state.occurrenceId,
      'status': state.status,
      'completedAt': isoOf(state.completedAt),
      'updatedAt': isoOf(state.updatedAt),
    };

Map<String, Object?> agentRunToPayload(AgentRun run) => <String, Object?>{
  'todoSyncId': run.todoSyncId,
  'claimToken': run.claimToken,
  'agentName': run.agentName,
  'modelId': normalizeModelIdRead(run.modelId),
  'spaceId': run.spaceId.trim().isEmpty
      ? personalSpaceSlug
      : run.spaceId.trim(),
  'tagsJson': run.tagsJson,
  'effortMinutesSnapshot': normalizeEffortMinutes(run.effortMinutesSnapshot),
  'actualMinutes': normalizeActualMinutesRead(run.actualMinutes),
  'status': run.status,
  'outcomeNotes': normalizeOutcomeNotesRead(run.outcomeNotes),
  'startedAt': isoOf(run.startedAt),
  'leaseExpiresAt': isoOf(run.leaseExpiresAt),
  'endedAt': isoOf(run.endedAt),
  'updatedAt': isoOf(run.updatedAt),
};

Map<String, Object?> reminderToPayload(Reminder reminder) => <String, Object?>{
  'parentType': reminder.parentType,
  'parentSyncId': reminder.parentSyncId,
  'triggerTime': isoOf(reminder.triggerTime),
  // The rule travels with the reminder. Without it a peer that receives the
  // parent's new reference cannot tell whether this trigger already includes
  // the move, which made reminder/parent arrival order decide the result.
  'offsetSeconds': reminder.offsetSeconds,
  'isTriggered': reminder.isTriggered,
};

Map<String, Object?> spaceToPayload(SpaceRecord space) => <String, Object?>{
  'slug': space.slug,
  'name': space.name,
  'description': space.description,
  'kind': space.kind,
  'color': space.color,
  'sortOrder': space.sortOrder,
  'deletedAt': isoOf(space.deletedAt),
  'createdAt': isoOf(space.createdAt),
  'updatedAt': isoOf(space.updatedAt),
};

Map<String, Object?> tagToPayload(Tag tag) => <String, Object?>{
  'name': tag.name,
  'color': tag.color,
};

/// §23: a calendar is an entity, not a label attached to its contents. The
/// payload carries the whole visible state so another device can create the
/// same calendar — name, colour and the Default flag — instead of inventing a
/// local row and adopting it the first time an event arrives.
Map<String, Object?> calendarToPayload(Calendar calendar) => <String, Object?>{
  'name': calendar.name,
  'color': calendar.color,
  'timezone': calendar.timezone,
  'isDefault': calendar.isDefault,
  'isActive': calendar.isActive,
  'sortOrder': calendar.sortOrder,
};

Map<String, Object?> tagAssociationToPayload({
  required String parentType,
  required String parentSyncId,
  required String tagSyncId,
}) => <String, Object?>{
  'parentType': parentType,
  'parentSyncId': parentSyncId,
  'tagSyncId': tagSyncId,
};

Map<String, Object?> attachmentToPayload(Attachment attachment) =>
    <String, Object?>{
      'parentType': attachment.parentType,
      'parentSyncId': attachment.parentSyncId,
      'fileName': attachment.fileName,
      'fileSize': attachment.fileSize,
      'mimeType': attachment.mimeType,
      'serverFileRef': attachment.serverFileRef,
    };

String requireString(Map<String, Object?> payload, String key) {
  final value = payload[key];
  if (value is! String) {
    throw FormatException('payload missing field: $key');
  }
  return value;
}

DateTime requireDateTime(Map<String, Object?> payload, String key) {
  final value = parseIso(payload[key]);
  if (value == null) {
    throw FormatException('payload missing datetime: $key');
  }
  return value;
}

int? optionalInt(Object? raw) => raw is int ? raw : null;
bool? optionalBool(Object? raw) => raw is bool ? raw : null;
String? optionalString(Object? raw) => raw is String ? raw : null;

/// Resolves the calendar ID from a sync payload.
///
/// Priority:
/// 1. If payload provides `calendarSyncId`, find a calendar whose `syncId` matches.
/// 2. If no `syncId` match and `raw` (local integer id) is provided, check if a calendar
///    with that integer ID exists. If that calendar does NOT have a conflicting syncId, match it.
/// 3. Otherwise, look for default/personal calendar, or create one if none exists.
Future<int> resolveCalendarId(
  AppDatabase db,
  Object? raw, {
  String? calendarSyncId,
}) async {
  if (calendarSyncId != null && calendarSyncId.isNotEmpty) {
    final bySyncId = await (db.select(
      db.calendars,
    )..where((t) => t.syncId.equals(calendarSyncId))).getSingleOrNull();
    if (bySyncId != null) return bySyncId.id;
  }

  // Fallback to integer id only if calendar has no conflicting syncId
  if (raw is int) {
    final byId = await (db.select(
      db.calendars,
    )..where((t) => t.id.equals(raw))).getSingleOrNull();
    if (byId != null) {
      if (calendarSyncId != null &&
          calendarSyncId.isNotEmpty &&
          byId.syncId == null) {
        // Link the incoming syncId to the local calendar
        await (db.update(db.calendars)..where((t) => t.id.equals(raw))).write(
          CalendarsCompanion(syncId: Value(calendarSyncId)),
        );
      }
      return raw;
    }
  }

  // §23: resolve onto the Default Calendar, not "whichever row is first".
  final first =
      await (db.select(db.calendars)
            ..where((t) => t.isDefault.equals(true))
            ..limit(1))
          .getSingleOrNull() ??
      await (db.select(db.calendars)
            ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)])
            ..limit(1))
          .getSingleOrNull();
  if (first != null) {
    if (calendarSyncId != null &&
        calendarSyncId.isNotEmpty &&
        first.syncId == null) {
      await (db.update(db.calendars)..where((t) => t.id.equals(first.id)))
          .write(CalendarsCompanion(syncId: Value(calendarSyncId)));
    }
    return first.id;
  }

  return db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          isDefault: const Value(true),
          syncId: calendarSyncId != null
              ? Value(calendarSyncId)
              : const Value.absent(),
        ),
      );
}
