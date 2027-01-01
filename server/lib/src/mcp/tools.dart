import 'dart:convert';
import 'dart:math';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:timezone/timezone.dart' as tz;

import '../data/busy_intervals.dart';
import '../data/record_query.dart';
import '../data/record_writer.dart';
import '../data/rrule_window.dart';
import '../db.dart';
import '../sync/idempotency.dart';
import 'relations.dart';
import 'schemas.dart';
import 'spaces.dart';

// The MCP tool surface: read and write workflow tools over
// record_query / record_writer / rrule_window. Handlers never see JSON-RPC —
// they throw McpToolException and endpoint.dart renders errors-as-tool-results.

class McpToolContext {
  McpToolContext({
    required this.db,
    required this.userId,
    required this.notifySeq,
    required this.idempotency,
    required this.now,
    this.space = personalSpaceSlug,
  });

  final AppDatabase db;
  final String userId;
  final void Function(String userId, int seq) notifySeq;
  final IdempotencyRegistry idempotency;
  final DateTime now;

  /// Default session space slug, resolved from `x-dayspark-space`
  /// (legacy alias `x-dayspark-project`); defaults to the personal space.
  final String space;
}

class _SpaceContext {
  const _SpaceContext(this.scope, this.registry);

  final TaskSpaceScope scope;
  final SpaceRegistry registry;
}

Future<_SpaceContext> _spaceContextFor(
  McpToolContext ctx,
  Map<String, Object?> args, {
  bool allowAll = true,
}) async {
  final registry = await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
  final scope = resolveTaskScopeWithRegistry(
    registry,
    ctx.space,
    args['space'],
    allowAll: allowAll,
  );
  return _SpaceContext(scope, registry);
}

class McpTool {
  const McpTool({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.readOnly,
    required this.destructive,
    this.isReadOnlyFor,
    required this.handler,
  });

  final String name;
  final String description;
  final Map<String, Object?> inputSchema;
  final bool readOnly;
  final bool destructive;
  final bool Function(Map<String, Object?> args)? isReadOnlyFor;
  final Future<Map<String, Object?>> Function(
    McpToolContext ctx,
    Map<String, Object?> args,
  )
  handler;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
    'annotations': <String, Object?>{
      'readOnlyHint': readOnly,
      'destructiveHint': destructive,
    },
  };
}

const int _maxWindowDays = 366;
const int _defaultListLimit = 50;
const int _maxListLimit = 200;
const int _maxOccurrenceWindowDays = 90;

Map<String, Object?> _objectSchema(
  Map<String, Object?> properties, {
  List<String> required = const [],
  String? description,
}) => <String, Object?>{
  'type': 'object',
  'additionalProperties': false,
  if (required.isNotEmpty) 'required': required,
  if (description != null) 'description': description,
  'properties': properties,
};

final Map<String, Object?> _limitSchema = {
  'type': 'integer',
  'minimum': 1,
  'maximum': _maxListLimit,
  'description': 'page size (default $_defaultListLimit, max $_maxListLimit)',
};

final Map<String, Object?> _idSchema = {'type': 'string', 'minLength': 1};

bool _trashed(RecordRow row) {
  if (row.deleted) {
    return true;
  }
  final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
  return payload['deletedAt'] != null;
}

String? _payloadIso(Object? raw) {
  if (raw is! String || raw.isEmpty) {
    return null;
  }
  final parsed = DateTime.tryParse(raw);
  return parsed == null ? raw : isoZ(parsed);
}

DateTime? _payloadInstant(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

final RegExp _isoDateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Parses a task due/until input, distinguishing date-only (`YYYY-MM-DD`) from
/// explicit timezone-qualified timestamps so clients never misinterpret
/// `00:00+08:00` or `00:00Z` as a date-only deadline.
({DateTime instant, bool hasTime}) _parseTaskDue(Object? raw, String field) {
  if (raw is String && _isoDateOnly.hasMatch(raw)) {
    final parts = raw.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final day = int.parse(parts[2]);
    final utc = DateTime.utc(year, month, day);
    if (utc.year != year || utc.month != month || utc.day != day) {
      throw mcpValidation(
        '$field must be a valid calendar date (YYYY-MM-DD)',
        hint: hintDatetime,
      );
    }
    return (instant: utc, hasTime: false);
  }
  return (instant: parseStrictUtc(raw, field), hasTime: true);
}

bool _hasClockTime(DateTime utc) =>
    utc.hour != 0 ||
    utc.minute != 0 ||
    utc.second != 0 ||
    utc.millisecond != 0 ||
    utc.microsecond != 0;

bool _isDateOnlyDue(Map<String, dynamic> payload, DateTime dueUtc) {
  final dueHasTime = payload['dueHasTime'];
  if (dueHasTime == false || dueHasTime == 'false' || dueHasTime == 0) {
    return true;
  }
  if (dueHasTime == null) {
    return !_hasClockTime(dueUtc);
  }
  return false;
}

String _formatDate(int year, int month, int day) =>
    '${year.toString().padLeft(4, '0')}-'
    '${month.toString().padLeft(2, '0')}-'
    '${day.toString().padLeft(2, '0')}';

/// Rejects an explicitly supplied one-shot reminder whose trigger is not
/// strictly after [now]. Recurring reminders expand per occurrence so the
/// series master is not rejected if the first timestamp is in the past.
void _validateOneShotReminder({
  required DateTime? reminder,
  required DateTime now,
  required bool isRecurring,
}) {
  if (reminder == null || isRecurring) return;
  if (!reminder.isAfter(now)) {
    throw McpToolException(
      'invalid_params',
      'reminder must be after the current time',
      'Pass a reminder datetime strictly in the future, or null to clear it.',
    );
  }
}

/// Keeps the formal recurrence group in sync when MCP updates due/start_date/
/// recurrence on a recurring task so record_writer does not return
/// WRITE_CONFLICT or violate payload invariants.
void _syncRecurrenceForTodoUpdate({
  required Map<String, dynamic> currentPayload,
  required Map<String, Object?> fields,
}) {
  final touchedLegacy =
      fields.containsKey('dueDate') ||
      fields.containsKey('startDate') ||
      fields.containsKey('rrule');
  if (!touchedLegacy) return;

  final currentRecurrence = TodoRecurrenceDto.fromTodoPayload(currentPayload);
  final spec = currentRecurrence.spec;
  if (spec == null) {
    if (currentRecurrence.legacyState == RecurrenceLegacyState.unknownLegacy &&
        fields.containsKey('rrule') &&
        fields['rrule'] == null) {
      fields.addAll(
        TodoRecurrenceDto(
          spec: null,
          revision: currentRecurrence.revision + 1,
          legacyState: null,
        ).toJson(),
      );
    }
    return;
  }

  if (fields.containsKey('rrule') && fields['rrule'] == null) {
    fields.addAll(
      TodoRecurrenceDto(
        spec: null,
        revision: currentRecurrence.revision + 1,
        legacyState: null,
      ).toJson(),
    );
    return;
  }

  final rawRule = fields.containsKey('rrule')
      ? fields['rrule'] as String
      : spec.rule.canonical;
  final trimmedRule = rawRule.trim();
  final effectiveRuleRaw = trimmedRule.toUpperCase().startsWith('RRULE:')
      ? trimmedRule.substring(6).trim()
      : trimmedRule;
  final effectiveDue = fields.containsKey('dueDate')
      ? _payloadInstant(fields['dueDate'])?.toUtc()
      : _payloadInstant(currentPayload['dueDate'])?.toUtc();
  final effectiveStart = fields.containsKey('startDate')
      ? _payloadInstant(fields['startDate'])?.toUtc()
      : _payloadInstant(currentPayload['startDate'])?.toUtc();

  final location = ianaLocation(spec.timeZone);
  RecurrenceAnchor anchorFrom(RecurrenceAnchorSource source, DateTime utc) {
    final sourceUpdated =
        (source == RecurrenceAnchorSource.due &&
            fields.containsKey('dueDate')) ||
        (source == RecurrenceAnchorSource.start &&
            fields.containsKey('startDate'));
    final dueHasTime = fields['dueHasTime'];
    final hasTime = source == RecurrenceAnchorSource.due &&
            fields.containsKey('dueHasTime')
        ? (dueHasTime is bool ? dueHasTime : _hasClockTime(utc))
        : _hasClockTime(utc);
    final useDate =
        spec.anchor.valueType == RecurrenceValueType.date &&
        !(sourceUpdated && hasTime);
    if (useDate) {
      return RecurrenceAnchor(
        source: source,
        value: LocalDate(utc.year, utc.month, utc.day),
      );
    }
    final local = tz.TZDateTime.from(utc, location);
    return RecurrenceAnchor(
      source: source,
      value: LocalDateTime(
        local.year,
        local.month,
        local.day,
        local.hour,
        local.minute,
        local.second,
      ),
    );
  }

  var anchor = spec.anchor;
  if (spec.anchor.source == RecurrenceAnchorSource.due) {
    if (fields.containsKey('dueDate')) {
      if (effectiveDue != null) {
        anchor = anchorFrom(RecurrenceAnchorSource.due, effectiveDue);
      } else if (effectiveStart != null) {
        anchor = anchorFrom(RecurrenceAnchorSource.start, effectiveStart);
      }
    }
  } else {
    if (fields.containsKey('startDate')) {
      if (effectiveStart != null) {
        anchor = anchorFrom(RecurrenceAnchorSource.start, effectiveStart);
      } else if (effectiveDue != null) {
        anchor = anchorFrom(RecurrenceAnchorSource.due, effectiveDue);
      }
    }
  }

  final RecurrenceSpec nextSpec;
  try {
    nextSpec = RecurrenceSpec.parse(
      anchor: anchor,
      timeZone: spec.timeZone,
      rrule: effectiveRuleRaw,
    );
  } on Object catch (error) {
    throw mcpValidation('invalid recurrence update: $error');
  }

  fields['rrule'] = nextSpec.rule.canonical;
  fields.addAll(
    TodoRecurrenceDto(
      spec: nextSpec,
      revision: currentRecurrence.revision + 1,
      legacyState: RecurrenceLegacyState.knownZoned,
    ).toJson(),
  );
}

String _requireValidOccurrenceId(
  Map<String, dynamic> taskPayload,
  Object? rawOccurrenceId, {
  required String action,
  bool rejectLegacyCompletedSeries = false,
}) {
  if (rawOccurrenceId is! String || rawOccurrenceId.isEmpty) {
    throw McpToolException(
      'invalid_params',
      'occurrence_id is required to $action a recurring task instance.',
      'Choose one occurrence from the recurring series.',
    );
  }
  if (rejectLegacyCompletedSeries && taskPayload['status'] == 'COMPLETED') {
    throw McpToolException(
      'invalid_state',
      'Reopen this legacy completed series before completing an instance.',
      'The old completion has no occurrence identity.',
    );
  }
  try {
    OccurrenceId.parse(rawOccurrenceId);
  } on Object {
    throw McpToolException(
      'invalid_params',
      'occurrence_id "$rawOccurrenceId" has an invalid format.',
      'Call list_task_occurrences to get canonical occurrence_id values.',
    );
  }
  final recurrence = TodoRecurrenceDto.fromTodoPayload(taskPayload);
  final spec = recurrence.spec;
  if (spec == null) {
    throw McpToolException(
      'invalid_params',
      'Cannot $action an occurrence for a task with unknown recurrence.',
      'Confirm the recurring series before operating on individual occurrences.',
    );
  }
  parseIanaZone(spec.timeZone, 'time_zone');
  var valid = false;
  try {
    valid = isOccurrenceValidForSpec(spec, rawOccurrenceId);
  } on Object {
    valid = false;
  }
  if (!valid) {
    throw McpToolException(
      'invalid_params',
      'occurrence_id "$rawOccurrenceId" does not belong to the recurring series.',
      'Call list_task_occurrences to inspect canonical occurrence_id values.',
    );
  }
  return rawOccurrenceId;
}

/// Breadth-first traversal of live descendant todos rooted at [rootId],
/// guarded by [visited] against cycles in legacy data.
Future<List<String>> _collectLiveDescendantTodoIds(
  McpToolContext ctx,
  String rootId,
) async {
  final allTodos =
      await (ctx.db.select(ctx.db.records)..where(
            (t) =>
                t.userId.equals(ctx.userId) &
                t.type.equals(RecordType.todo.wireName),
          ))
          .get();
  final childrenByParent = <String, List<RecordRow>>{};
  for (final row in allTodos) {
    if (_trashed(row)) continue;
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final parentSyncId = payload['parentSyncId'];
    if (parentSyncId is String && parentSyncId.isNotEmpty) {
      childrenByParent.putIfAbsent(parentSyncId, () => <RecordRow>[]).add(row);
    }
  }
  final visited = <String>{rootId};
  final queue = <String>[rootId];
  final descendants = <String>[];
  while (queue.isNotEmpty) {
    final current = queue.removeAt(0);
    final children = childrenByParent[current];
    if (children == null) continue;
    for (final child in children) {
      if (!visited.add(child.id)) continue;
      descendants.add(child.id);
      queue.add(child.id);
    }
  }
  return descendants;
}

Future<RecordRow?> _findRow(
  McpToolContext ctx,
  String id, {
  required String type,
}) {
  return (ctx.db.select(ctx.db.records)..where(
        (t) =>
            t.userId.equals(ctx.userId) & t.id.equals(id) & t.type.equals(type),
      ))
      .getSingleOrNull();
}

/// Rejects a parent chain that reaches `taskId` (self-reference or any deeper
/// descendant), including chains broken by deleted or missing rows. The
/// `visited` set bounds traversal on legacy cyclic data.
Future<void> _rejectTaskParentCycle(
  McpToolContext ctx, {
  required String taskId,
  required String parentId,
}) async {
  final visited = <String>{parentId};
  var cursor = parentId;
  while (true) {
    if (cursor == taskId) {
      throw McpToolException(
        mcpCodeTaskCycle,
        'parent task $parentId would create a cycle with task $taskId',
        hintTaskCycle,
        details: {'task_id': taskId, 'parent_id': parentId},
      );
    }
    final row = await _findTodoBySyncId(ctx, cursor);
    if (row == null || _trashed(row)) break;
    final next =
        (jsonDecode(row.payloadJson) as Map<String, dynamic>)['parentSyncId'];
    if (next is! String || next.isEmpty || !visited.add(next)) break;
    cursor = next;
  }
}

Future<RecordRow?> _findTodoBySyncId(McpToolContext ctx, String syncId) async {
  if (syncId.isEmpty) return null;
  return (ctx.db.select(ctx.db.records)..where(
        (t) =>
            t.userId.equals(ctx.userId) &
            t.id.equals(syncId) &
            t.type.equals(RecordType.todo.wireName),
      ))
      .getSingleOrNull();
}

Future<String> _allocationParentSpace(
  McpToolContext ctx,
  Map<String, dynamic> allocationPayload,
) async {
  final todoSyncId = allocationPayload['todoSyncId'];
  if (todoSyncId is! String) return personalSpaceSlug;
  final parent = await _findTodoBySyncId(ctx, todoSyncId);
  if (parent == null) return personalSpaceSlug;
  return taskSpaceOfRecord(parent);
}

Future<void> _requireAllocationScope(
  McpToolContext ctx,
  RecordRow allocation,
  Object? spaceArg,
) async {
  final payload = jsonDecode(allocation.payloadJson) as Map<String, dynamic>;
  final parentSpace = await _allocationParentSpace(ctx, payload);
  final registry = await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
  final scope = resolveTaskScopeWithRegistry(
    registry,
    ctx.space,
    spaceArg,
    allowAll: true,
  );
  if (!scope.allows(parentSpace)) {
    throwTaskSpaceScope(
      'task allocation ${allocation.id}',
      parentSpace,
      scope,
      registry,
    );
  }
}

Future<RecordRow> _requireVisible(
  McpToolContext ctx, {
  required String id,
  required String type,
  Object? spaceArg,
}) async {
  final row = await _findRow(ctx, id, type: type);
  if (row == null || _trashed(row)) {
    if (type == 'event') {
      throw McpToolException(
        mcpCodeEventNotFound,
        'event not found: $id',
        hintEventNotFound,
      );
    } else if (type == 'todo') {
      throw McpToolException(
        mcpCodeTaskNotFound,
        'task not found: $id',
        hintTaskNotFound,
      );
    } else if (type == RecordType.taskAllocation.wireName) {
      throw McpToolException(
        mcpCodeAllocationNotFound,
        'task allocation not found: $id',
        hintAllocationNotFound,
      );
    }
    throw mcpValidation('record not found: $id');
  }
  if (type == 'todo') {
    final registry = await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
    final scope = resolveTaskScopeWithRegistry(
      registry,
      ctx.space,
      spaceArg,
      allowAll: true,
    );
    requireTaskSpaceAccess(row, scope, registry);
  } else if (type == RecordType.taskAllocation.wireName) {
    await _requireAllocationScope(ctx, row, spaceArg);
  }
  return row;
}

/// Guard for overwriting edits the human made after the agent last saw it.
/// Re-reading with `expected_rev` from the current state is the stronger
/// contract; otherwise an explicit `confirm: true` is required.
void _guardHumanEdit(
  Map<String, Object?> args,
  Map<String, dynamic> payload,
  int rowRev,
) {
  if (args.containsKey('expected_rev') &&
      args['expected_rev'] is int &&
      args['expected_rev'] != rowRev) {
    throw McpToolException(
      mcpCodeWriteConflict,
      'task revision changed: expected ${args['expected_rev']}, current $rowRev',
      'Re-read the task with get_task, merge your change, and retry with '
          'expected_rev: $rowRev.',
      details: {'current_rev': rowRev},
    );
  }
  final confirmedByRev =
      args['expected_rev'] is int && args['expected_rev'] == rowRev;
  if (payload['lastModifiedBy'] == 'human' &&
      args['confirm'] != true &&
      !confirmedByRev) {
    throw McpToolException(
      mcpCodeConfirmationRequired,
      'task was last modified by the human; agent edits need confirmation',
      hintConfirmationRequired,
      details: {'last_modified_by': 'human', 'rev': rowRev},
    );
  }
}

void _guardExpectedRev(Map<String, Object?> args, int rowRev) {
  if (args.containsKey('expected_rev') &&
      args['expected_rev'] is int &&
      args['expected_rev'] != rowRev) {
    throw McpToolException(
      mcpCodeWriteConflict,
      'record revision changed: expected ${args['expected_rev']}, current $rowRev',
      'Re-read the record, merge your change, and retry with expected_rev: $rowRev.',
      details: {'current_rev': rowRev},
    );
  }
}

void _requireConfirm(Map<String, Object?> args, String reason, {required Map<String, Object?> details}) {
  if (args['confirm'] == true) return;
  throw McpToolException(
    mcpCodeConfirmationRequired,
    'confirmation required: $reason',
    hintConfirmationRequired,
    details: details,
  );
}

Map<String, Object?> eventJson(
  RecordRow row, {
  RelationIndex relations = RelationIndex.empty,
}) {
  final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
  final reminders = relations.remindersOf(row.id);
  return <String, Object?>{
    'event_id': row.id,
    'title': payload['summary'],
    'start': _payloadIso(payload['startDt']),
    'end': _payloadIso(payload['endDt']),
    'all_day': payload['isAllDay'] == true,
    'description': payload['description'],
    'location': payload['location'],
    'recurrence': payload['rrule'],
    'tags': relations.tagsOf(row.id),
    'reminders': reminders,
    'trashed': _trashed(row),
    'created_at': _payloadIso(payload['createdAt']),
    'updated_at': _payloadIso(payload['updatedAt']),
    'rev': row.rev,
  };
}

Map<String, Object?> taskJson(
  RecordRow row, {
  RelationIndex relations = RelationIndex.empty,
  DateTime? now,
}) {
  final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
  final reminders = relations.remindersOf(row.id);
  final legacyReminder = _payloadIso(payload['reminderTriggerTime']);
  final claimedByAgent = normalizeAgentNameRead(payload['claimedByAgent']);
  final effectiveNow = (now ?? DateTime.now()).toUtc();
  return <String, Object?>{
    'task_id': row.id,
    'title': payload['summary'],
    'due': _payloadIso(payload['dueDate']),
    'start_date': _payloadIso(payload['startDate']),
    'priority': payload['priority'] ?? 0,
    'status': payload['status'] ?? 'NEEDS-ACTION',
    'description': payload['description'],
    // Tags live as entities (§23). `payload['tags']` is only a fallback for
    // tasks written by an older build, which stored bare strings here.
    'tags': relations.tagsOf(row.id).isNotEmpty
        ? relations.tagsOf(row.id)
        : (payload['tags'] is List ? payload['tags'] : const <String>[]),
    'percent': payload['percentComplete'] ?? 0,
    'effort_minutes': payload['effortMinutes'],
    'ai_autonomy': payload['aiAutonomy'],
    'ai_autonomy_reason': payload['aiAutonomyReason'],
    'completed_at': _payloadIso(payload['completedAt']),
    'trashed': _trashed(row),
    'created_at': _payloadIso(payload['createdAt']),
    'updated_at': _payloadIso(payload['updatedAt']),
    'calendar_id': payload['calendarId'],
    'calendar_sync_id': payload['calendarSyncId'],
    'parent_id': payload['parentSyncId'],
    'recurrence': payload['rrule'],
    'reminders': reminders,
    'reminder': reminders.isNotEmpty ? reminders.first : legacyReminder,
    'space': taskSpaceOfPayload(payload),
    'created_by': payload['createdBy'] ?? 'human',
    'last_modified_by': payload['lastModifiedBy'] ?? 'human',
    if (claimedByAgent != null)
      'active_claim': <String, Object?>{
        'agent_name': claimedByAgent,
        'model_id': normalizeModelIdRead(payload['claimedByModel']),
        'claimed_at': _payloadIso(payload['claimedAt']),
        'claim_expires_at': _payloadIso(payload['claimExpiresAt']),
        'is_expired': _isClaimExpired(payload, effectiveNow),
      },
    'rev': row.rev,
  };
}

class _PageRelations {
  const _PageRelations({required this.events, required this.todos});

  final RelationIndex events;
  final RelationIndex todos;
}

Future<_PageRelations> _relationsForPage(
  McpToolContext ctx,
  List<RecordRow> rows,
) async {
  final eventIds = [
    for (final row in rows)
      if (row.type == 'event') row.id,
  ];
  final todoIds = [
    for (final row in rows)
      if (row.type == 'todo') row.id,
  ];
  final events = await loadRelations(
    ctx.db,
    ctx.userId,
    parentType: 'event',
    parentIds: eventIds,
  );
  final todos = await loadRelations(
    ctx.db,
    ctx.userId,
    parentType: 'todo',
    parentIds: todoIds,
  );
  return _PageRelations(events: events, todos: todos);
}

/// Distinguishes "argument not supplied" from "argument supplied as null".
class _Absent {
  const _Absent();
}

Future<Map<String, Object?>> _taskJsonFor(
  McpToolContext ctx,
  RecordRow row,
) async {
  final relations = await loadRelations(
    ctx.db,
    ctx.userId,
    parentType: 'todo',
    parentIds: [row.id],
  );
  return taskJson(row, relations: relations, now: ctx.now);
}

Future<Map<String, Object?>> _eventJsonFor(
  McpToolContext ctx,
  RecordRow row,
) async {
  final relations = await loadRelations(
    ctx.db,
    ctx.userId,
    parentType: 'event',
    parentIds: [row.id],
  );
  return eventJson(row, relations: relations);
}

Map<String, Object?> _allocationJsonFromComponents({
  required String id,
  required Map<String, dynamic> payload,
  required int rev,
  required bool deleted,
}) {
  return <String, Object?>{
    'allocation_id': id,
    'task_id': payload['todoSyncId'],
    if (payload['occurrenceId'] != null)
      'occurrence_id': payload['occurrenceId'],
    'start': _payloadIso(payload['startAt']),
    'end': _payloadIso(payload['endAt']),
    'state': payload['state'],
    'trashed': deleted || payload['deletedAt'] != null,
    'created_at': _payloadIso(payload['createdAt']),
    'updated_at': _payloadIso(payload['updatedAt']),
    'created_by': payload['createdBy'] ?? 'human',
    'last_modified_by': payload['lastModifiedBy'] ?? 'human',
    'rev': rev,
  };
}

Map<String, Object?> allocationJson(RecordRow row) {
  final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
  return _allocationJsonFromComponents(
    id: row.id,
    payload: payload,
    rev: row.rev,
    deleted: row.deleted,
  );
}

Map<String, Object?> allocationJsonFromSyncRecord(SyncRecord record) {
  return _allocationJsonFromComponents(
    id: record.id,
    payload: record.payload,
    rev: record.rev,
    deleted: record.deleted,
  );
}

Future<({SyncRecord record, OpResult op})?> _checkIdempotentReplay(
  McpToolContext ctx, {
  required String? idempotencyKey,
  required Map<String, Object?> requestArgs,
  required String type,
}) async {
  if (idempotencyKey == null) return null;
  final fingerprint = stableJson(requestArgs);
  if (ctx.idempotency.contains(ctx.userId, idempotencyKey)) {
    if (!ctx.idempotency.matches(ctx.userId, idempotencyKey, fingerprint)) {
      throw mcpValidation(
        'idempotency_key "$idempotencyKey" was reused with a different request body',
        hint: hintIdempotencyReuse,
      );
    }
  }
  final stored = await findSyncOp(ctx.db, idempotencyKey);
  if (stored != null && stored.userId == ctx.userId) {
    final storedResult = decodeStoredOpResult(stored);
    final record = storedResult.serverRecord;
    if (record != null && record.type.wireName == type) {
      if (!ctx.idempotency.contains(ctx.userId, idempotencyKey)) {
        ctx.idempotency.record(ctx.userId, idempotencyKey, fingerprint);
      }
      return (record: record, op: storedResult);
    }
  }
  return null;
}

bool _isOpenStatus(Object? status) =>
    status != 'COMPLETED' && status != 'CANCELLED';

bool _matchesStatus(Map<String, dynamic> payload, String filter) {
  final status = payload['status'] ?? 'NEEDS-ACTION';
  return switch (filter) {
    'open' => _isOpenStatus(status),
    'completed' => status == 'COMPLETED',
    'cancelled' => status == 'CANCELLED',
    'any' => true,
    _ => true,
  };
}

Future<Map<String, Object?>> _opJson(OpResult result) async =>
    <String, Object?>{
      'opId': result.opId,
      'status': result.status.name,
      if (result.code != null) 'code': result.code,
      'rev': result.serverRecord?.rev,
    };

// Single write path for every AI mutation: opId = idempotency_key when the
// caller supplied one (with per-record fingerprint enforcement), otherwise a
// fresh uuid; lands in applyInternalOp so LWW/seq/post-commit notify match
// the HTTP push route exactly.
Future<OpResult> _applyWrite(
  McpToolContext ctx, {
  required String recordId,
  required RecordType type,
  required Map<String, Object?> fields,
  required Map<String, Object?> requestArgs,
  String? idempotencyKey,
}) async {
  final opId = idempotencyKey ?? newOpId();
  if (idempotencyKey != null) {
    final fingerprint = stableJson(requestArgs);
    if (ctx.idempotency.contains(ctx.userId, opId) &&
        !ctx.idempotency.matches(ctx.userId, opId, fingerprint)) {
      throw mcpValidation(
        'idempotency_key "$idempotencyKey" was reused with a different request body',
        hint: hintIdempotencyReuse,
      );
    }
    final result = await applyInternalOp(
      db: ctx.db,
      userId: ctx.userId,
      op: PushOp(
        opId: opId,
        op: OpType.upsert,
        recordId: recordId,
        type: type,
        fields: fields,
      ),
      notify: ctx.notifySeq,
    );
    ctx.idempotency.record(ctx.userId, opId, fingerprint);
    return result;
  }
  return applyInternalOp(
    db: ctx.db,
    userId: ctx.userId,
    op: PushOp(
      opId: opId,
      op: OpType.upsert,
      recordId: recordId,
      type: type,
      fields: fields,
    ),
    notify: ctx.notifySeq,
  );
}

Future<OpResult> _writeChecked(
  McpToolContext ctx, {
  required String recordId,
  required RecordType type,
  required Map<String, Object?> fields,
  required Map<String, Object?> requestArgs,
  String? idempotencyKey,
}) async {
  final result = await _applyWrite(
    ctx,
    recordId: recordId,
    type: type,
    fields: fields,
    requestArgs: requestArgs,
    idempotencyKey: idempotencyKey,
  );
  if (result.status == OpStatus.conflict) {
    throw McpToolException(
      mcpCodeWriteConflict,
      'write conflicted with a newer tombstone (code: ${result.code})',
      defaultHint(mcpCodeWriteConflict),
    );
  }
  if (result.status != OpStatus.applied) {
    throw McpToolException(
      mcpCodeWriteRejected,
      'write rejected by the sync layer (code: ${result.code})',
      'Retry with a complete, valid record body; check for a type mismatch '
          'on an existing record id.',
    );
  }
  return result;
}

String _requireTitle(Object? raw, String field) {
  if (raw is! String || raw.trim().isEmpty) {
    throw mcpValidation(
      '$field must be a non-empty string',
      hint: 'Provide a short, specific $field.',
    );
  }
  return raw.trim();
}

/// R9.1 §53: MCP boundary for the AI autonomy judgement. Accepts null, a
/// blank string (not judged) or one of the canonical wire tokens after trim;
/// anything else is a VALIDATION error with a hint naming the valid values.
String? _parseAiAutonomy(Object? raw, String field) {
  try {
    return normalizeAiAutonomyWire(raw);
  } on FormatException {
    throw mcpValidation(
      '$field must be "$aiAutonomyAutonomous", "$aiAutonomyHumanRequired" or null',
      hint:
          'Use "$aiAutonomyAutonomous" when an agent can finish the task alone, '
          '"$aiAutonomyHumanRequired" when the human must take part, or null to '
          'clear the judgement (its reason is cleared too).',
    );
  }
}

String? _parseAiAutonomyReason(Object? raw, String field) {
  try {
    return normalizeAiAutonomyReasonWire(raw);
  } on FormatException {
    throw mcpValidation(
      '$field must be a string of at most $aiAutonomyReasonMaxLength characters or null',
      hint:
          'Write one short sentence explaining the judgement, or pass null to clear it.',
    );
  }
}

int _limitOf(Object? raw, {int fallback = _defaultListLimit}) {
  if (raw == null) {
    return fallback;
  }
  if (raw is! int) {
    throw mcpValidation('limit must be an integer');
  }
  if (raw < 1 || raw > _maxListLimit) {
    throw mcpValidation('limit must be between 1 and $_maxListLimit');
  }
  return raw;
}

void _checkWindow(DateTime from, DateTime to, String tool) {
  if (!to.isAfter(from)) {
    throw mcpValidation('$tool: to must be after from');
  }
  if (to.difference(from) > const Duration(days: _maxWindowDays)) {
    throw McpToolException(
      mcpCodeWindowTooLarge,
      '$tool window spans more than $_maxWindowDays days',
      hintWindowTooLarge,
    );
  }
}

// Pages queryRecords until [predicate] fills [limit] rows or the set is
// exhausted, so status/inbox post-filters keep a stable cursor contract
// (next_cursor = last delivered id, null when the set ended).
Future<({List<RecordRow> rows, String? nextCursor})> _collect(
  McpToolContext ctx, {
  RecordType? type,
  bool trashedOnly = false,
  DateTime? from,
  DateTime? to,
  String? dueOn,
  DateTime? dueFrom,
  DateTime? dueTo,
  String? search,
  String? cursor,
  String timezone = 'UTC',
  required int limit,
  required bool Function(RecordRow row) predicate,
}) async {
  final rows = <RecordRow>[];
  var currentCursor = cursor;
  while (true) {
    final page = await queryRecords(
      ctx.db,
      userId: ctx.userId,
      type: type,
      trashedOnly: trashedOnly,
      from: from,
      to: to,
      dueOn: dueOn,
      dueFrom: dueFrom,
      dueTo: dueTo,
      timezone: timezone,
      search: search,
      cursor: currentCursor,
      limit: limit,
    );
    for (final row in page.records) {
      if (!predicate(row)) {
        continue;
      }
      rows.add(row);
      if (rows.length >= limit) {
        return (rows: rows, nextCursor: row.id);
      }
    }
    if (!page.hasMore || page.nextCursor == null) {
      return (rows: rows, nextCursor: null);
    }
    currentCursor = page.nextCursor;
  }
}

Map<String, Object?> _taskPayloadCreate({
  required String title,
  required DateTime now,
  DateTime? due,
  bool? dueHasTime,
  DateTime? startDate,
  int? priority,
  Object? description,
  Object? calendarId,
  String? calendarSyncId,
  String? parentSyncId,
  String? rrule,
  int? effortMinutes,
  String? aiAutonomy,
  String? aiAutonomyReason,
  String space = personalSpaceSlug,
}) {
  return <String, Object?>{
    'summary': title,
    'description': description is String ? description : null,
    'dueDate': due == null ? null : isoZ(due),
    if (due == null)
      'dueHasTime': null
    else if (dueHasTime != null)
      'dueHasTime': dueHasTime,
    'startDate': startDate == null ? null : isoZ(startDate),
    'priority': priority ?? 0,
    'status': 'NEEDS-ACTION',
    'rrule': rrule,
    'completedAt': null,
    'percentComplete': 0,
    'effortMinutes': effortMinutes != null && effortMinutes > 0
        ? effortMinutes
        : null,
    // R9.1 §53: a null (or absent) judgement forces its reason to null.
    'aiAutonomy': aiAutonomy,
    'aiAutonomyReason': aiAutonomy == null ? null : aiAutonomyReason,
    'deletedAt': null,
    'createdAt': isoZ(now),
    'updatedAt': isoZ(now),
    'sortOrder': 0,
    // §23: the calendar travels as an identity. An integer is a device-local
    // row id and is kept only for a single-device account.
    if (calendarId is int) 'calendarId': calendarId,
    if (calendarSyncId != null) 'calendarSyncId': calendarSyncId,
    if (parentSyncId != null) 'parentSyncId': parentSyncId,
    'spaceId': space,
    'createdBy': 'agent',
    'lastModifiedBy': 'agent',
  };
}

Map<String, Object?> _eventPayloadCreate({
  required String title,
  required DateTime start,
  required DateTime end,
  required DateTime now,
  bool allDay = false,
  Object? description,
  Object? location,
  String? rrule,
  Object? calendarId,
  String? calendarSyncId,
  String? timezone,
}) {
  return <String, Object?>{
    'summary': title,
    'description': description is String ? description : null,
    'startDt': isoZ(start),
    'endDt': isoZ(end),
    'isAllDay': allDay,
    'location': location is String ? location : null,
    'rrule': rrule,
    if (timezone != null) 'timezone': timezone,
    'deletedAt': null,
    'createdAt': isoZ(now),
    'updatedAt': isoZ(now),
    if (calendarId is int) 'calendarId': calendarId,
    if (calendarSyncId != null) 'calendarSyncId': calendarSyncId,
  };
}

final List<McpTool> mcpTools = <McpTool>[
  McpTool(
    name: 'get_events',
    description:
        'List calendar events in a time window (defaults: now → now+7d, max 366 days) '
        'with recurring events expanded into instances.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'from': {
        'type': 'string',
        'description': 'ISO 8601 datetime with timezone (default: now)',
      },
      'to': {
        'type': 'string',
        'description': 'ISO 8601 datetime with timezone (default: from+7 days)',
      },
      'timezone': {
        'type': 'string',
        'description':
            'IANA timezone name (validated; window is instant-based)',
      },
      'limit': _limitSchema,
    }),
    handler: (ctx, args) async {
      final now = ctx.now.toUtc();
      final from = args['from'] == null
          ? now
          : parseStrictUtc(args['from'], 'from');
      final to = args['to'] == null
          ? from.add(const Duration(days: 7))
          : parseStrictUtc(args['to'], 'to');
      _checkWindow(from, to, 'get_events');
      if (args['timezone'] != null) {
        parseIanaZone(args['timezone'], 'timezone');
      }
      final limit = _limitOf(args['limit']);

      final page = await queryRecords(
        ctx.db,
        userId: ctx.userId,
        type: RecordType.event,
        from: from,
        to: to,
        timezone: args['timezone'] as String? ?? 'UTC',
        limit: _maxListLimit,
      );
      final expansion = expandRecordsInWindow(page.records, from: from, to: to);
      final all = expansion.instances;
      final eventRelations = await loadRelations(
        ctx.db,
        ctx.userId,
        parentType: 'event',
        parentIds: all.map((instance) => instance.master.id).toSet(),
      );
      final events = <Map<String, Object?>>[];
      var truncated = expansion.truncated || page.hasMore;
      for (var i = 0; i < all.length; i++) {
        if (events.length >= limit) {
          truncated = true;
          break;
        }
        final instance = all[i];
        final payload =
            jsonDecode(instance.master.payloadJson) as Map<String, dynamic>;
        events.add(<String, Object?>{
          'event_id': instance.master.id,
          'title': payload['summary'],
          'start': isoZ(instance.start),
          'end': isoZ(instance.end),
          'all_day': payload['isAllDay'] == true,
          'description': payload['description'],
          'location': payload['location'],
          'recurrence': payload['rrule'],
          'is_recurrence':
              payload['rrule'] is String &&
              (payload['rrule'] as String).isNotEmpty,
          'tags': eventRelations.tagsOf(instance.master.id),
          'reminders': eventRelations.remindersOf(instance.master.id),
        });
      }
      return <String, Object?>{
        'events': events,
        'truncated': truncated,
        'invalid_rrule_ids': expansion.invalidRruleIds,
        'window': {'from': isoZ(from), 'to': isoZ(to)},
      };
    },
  ),
  McpTool(
    name: 'get_event',
    description:
        'Fetch one event by id (live records only; see list_trash for discarded ones).',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({'event_id': _idSchema}, required: ['event_id']),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['event_id']! as String,
        type: 'event',
      );
      return {'event': await _eventJsonFor(ctx, row)};
    },
  ),
  McpTool(
    name: 'list_tasks',
    description:
        'List tasks with filter (today|overdue|upcoming|inbox), status, due range and cursor pagination. '
        'Day buckets and date-only tasks (00:00Z) use `timezone` (IANA, default UTC); timed overdue/upcoming compare UTC instants. '
        'Pass due_before/due_after for explicit ranges. By default returns tasks in the '
        'session space plus the shared inbox; pass space to target one space or "all" to read every space.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'filter': {
        'type': 'string',
        'enum': ['today', 'overdue', 'upcoming', 'inbox'],
      },
      'status': {
        'type': 'string',
        'enum': ['open', 'completed', 'cancelled', 'any'],
        'description': 'completion filter (default: any)',
      },
      'timezone': {
        'type': 'string',
        'description':
            'IANA timezone name for local-day buckets such as filter=today '
            '(default: UTC)',
      },
      'due_before': {'type': 'string'},
      'due_after': {'type': 'string'},
      'space': {'type': 'string', 'description': 'Space slug, or "all" for every space (default: session space + shared inbox)'},
      'limit': _limitSchema,
      'cursor': {'type': 'string'},
    }),
    handler: (ctx, args) async {
      final timezone = args['timezone'] == null
          ? 'UTC'
          : parseIanaZone(args['timezone'], 'timezone');
      final now = ctx.now.toUtc();
      String? dueOn;
      DateTime? dueFrom;
      DateTime? dueTo;
      var requireOpen = false;
      var requireNoDue = false;

      final filter = args['filter'] as String?;
      final localNow = tz.TZDateTime.from(now, ianaLocation(timezone));
      final localToday = _formatDate(
        localNow.year,
        localNow.month,
        localNow.day,
      );
      final (_, localDayEnd) = localDayBoundsUtc(localToday, timezone);
      final localTodayUtcMidnight = DateTime.utc(
        localNow.year,
        localNow.month,
        localNow.day,
      );
      switch (filter) {
        case 'today':
          dueOn = localToday;
        case 'upcoming':
          // Widen SQL bound so date-only 00:00Z tasks due localToday in
          // negative timezones reach the exact predicate below.
          dueFrom = localTodayUtcMidnight.isBefore(now)
              ? localTodayUtcMidnight
              : now;
        case 'overdue':
          // Widen SQL bound past localDayEnd so the predicate below can
          // separate timed tasks (< now) from date-only tasks (< localToday).
          dueTo = localDayEnd.isAfter(now) ? localDayEnd : now;
          requireOpen = args['status'] == null;
        case 'inbox':
          requireNoDue = true;
      }
      if (args['due_before'] != null) {
        final bound = parseStrictUtc(args['due_before'], 'due_before');
        dueTo = dueTo == null || bound.isBefore(dueTo) ? bound : dueTo;
      }
      if (args['due_after'] != null) {
        final bound = parseStrictUtc(args['due_after'], 'due_after');
        dueFrom = dueFrom == null || bound.isAfter(dueFrom) ? bound : dueFrom;
      }
      final statusFilter = args['status'] as String? ?? 'any';
      final limit = _limitOf(args['limit']);
      final spaceCtx = await _spaceContextFor(ctx, args);

      bool predicate(RecordRow row) {
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        if (requireNoDue && payload['dueDate'] != null) {
          return false;
        }
        if (filter == 'overdue') {
          final dueUtc = _payloadInstant(payload['dueDate'])?.toUtc();
          if (dueUtc == null) return false;
          if (_isDateOnlyDue(payload, dueUtc)) {
            if (_formatDate(dueUtc.year, dueUtc.month, dueUtc.day)
                    .compareTo(localToday) >=
                0) {
              return false;
            }
          } else if (!dueUtc.isBefore(now)) {
            return false;
          }
        } else if (filter == 'upcoming') {
          final dueUtc = _payloadInstant(payload['dueDate'])?.toUtc();
          if (dueUtc == null) return false;
          if (_isDateOnlyDue(payload, dueUtc)) {
            if (_formatDate(dueUtc.year, dueUtc.month, dueUtc.day)
                    .compareTo(localToday) <
                0) {
              return false;
            }
          } else if (dueUtc.isBefore(now)) {
            return false;
          }
        }
        if (requireOpen && !_isOpenStatus(payload['status'])) {
          return false;
        }
        if (!spaceCtx.scope.allows(taskSpaceOfPayload(payload))) {
          return false;
        }
        return _matchesStatus(payload, statusFilter);
      }

      final collected = await _collect(
        ctx,
        type: RecordType.todo,
        dueOn: dueOn,
        dueFrom: dueFrom,
        dueTo: dueTo,
        timezone: timezone,
        cursor: args['cursor'] as String?,
        limit: limit,
        predicate: predicate,
      );
      final relations = await loadRelations(
        ctx.db,
        ctx.userId,
        parentType: 'todo',
        parentIds: collected.rows.map((row) => row.id),
      );
      return <String, Object?>{
        'tasks': [
          for (final row in collected.rows)
            taskJson(row, relations: relations, now: ctx.now),
        ],
        'next_cursor': collected.nextCursor,
        'has_more': collected.nextCursor != null,
        'session_space': ctx.space,
        if (spaceCtx.scope.explicitSpace != null)
          'space_filter': spaceCtx.scope.explicitSpace,
        if (spaceCtx.scope.all) 'space_filter': 'all',
      };
    },
  ),
  McpTool(
    name: 'get_task',
    description:
        'Fetch one task by id (live records only; see list_trash for discarded ones).',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'task_id': _idSchema,
      'space': {'type': 'string', 'description': 'Explicitly target this space slug'},
    }, required: ['task_id']),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['task_id']! as String,
        type: 'todo',
        spaceArg: args['space'],
      );
      return {'task': await _taskJsonFor(ctx, row)};
    },
  ),
  McpTool(
    name: 'list_task_occurrences',
    description:
        'Expand one known recurring task in a bounded UTC window (maximum 90 days) and return canonical occurrence_id values and sparse instance status. actionable is true only while the obligation is pending; completed and skipped occurrences are not actionable.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'task_id': _idSchema,
        'space': {'type': 'string', 'description': 'Explicitly target this space slug'},
        'from': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
        'to': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
      },
      required: ['task_id', 'from', 'to'],
    ),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['task_id']! as String,
        type: 'todo',
        spaceArg: args['space'],
      );
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      final recurrence = TodoRecurrenceDto.fromTodoPayload(payload);
      final spec = recurrence.spec;
      if (spec == null) {
        throw mcpValidation(
          'task is not a known recurring series',
          hint:
              'Unknown legacy recurrence cannot be expanded until explicitly confirmed.',
        );
      }
      final from = parseStrictUtc(args['from'], 'from');
      final to = parseStrictUtc(args['to'], 'to');
      if (!to.isAfter(from) ||
          to.difference(from) >
              const Duration(days: _maxOccurrenceWindowDays)) {
        throw mcpValidation(
          'occurrence window must be positive and at most 90 days',
        );
      }
      final RecurrenceWindow window;
      if (spec.anchor.valueType == RecurrenceValueType.date) {
        final zone = ianaLocation(spec.timeZone);
        final localFrom = tz.TZDateTime.from(from, zone);
        final localTo = tz.TZDateTime.from(to, zone);
        final isLocalToMidnight = !_hasClockTime(localTo);
        final endDate = LocalDate(localTo.year, localTo.month, localTo.day);
        window = LocalDateWindow(
          startInclusive: LocalDate(
            localFrom.year,
            localFrom.month,
            localFrom.day,
          ),
          endExclusive: isLocalToMidnight ? endDate : endDate.addDays(1),
        );
      } else {
        window = InstantWindow(startInclusive: from, endExclusive: to);
      }
      final List<RecurrenceOccurrence> occurrences;
      try {
        occurrences = const RecurrenceEngine().expand(
          spec,
          window: window,
          limit: 10000,
        );
      } on Object catch (error) {
        throw mcpValidation('occurrence expansion failed: $error');
      }
      final stateIds = occurrences
          .map(
            (occurrence) => taskInstanceStateRecordId(
              row.id,
              occurrence.occurrenceId.value,
            ),
          )
          .toSet();
      final stateRows = stateIds.isEmpty
          ? const <RecordRow>[]
          : await (ctx.db.select(ctx.db.records)..where(
                  (record) =>
                      record.userId.equals(ctx.userId) &
                      record.type.equals(
                        RecordType.taskInstanceState.wireName,
                      ) &
                      record.deleted.equals(false) &
                      record.id.isIn(stateIds),
                ))
                .get();
      final stateById = <String, Map<String, dynamic>>{};
      for (final stateRow in stateRows) {
        final decoded = jsonDecode(stateRow.payloadJson);
        if (decoded is! Map) continue;
        final state = Map<String, dynamic>.from(decoded);
        final occId = state['occurrenceId'];
        if (occId is! String || occId.isEmpty) continue;
        stateById[occId] = state;
      }
      final occurrencesJson = occurrences.map((occurrence) {
        final state = stateById[occurrence.occurrenceId.value];
        return <String, Object?>{
          'task_id': row.id,
          'occurrence_id': occurrence.occurrenceId.value,
          'nominal': occurrence.nominal.canonical,
          'resolved_at': occurrence.resolvedInstant == null
              ? null
              : isoZ(occurrence.resolvedInstant!),
          'status': state?['status'] ?? 'pending',
          'actionable': state == null || state['status'] == 'pending',
          'time_zone': spec.timeZone,
        };
      }).toList();
      return {
        'task_id': row.id,
        'recurrence': {
          'anchor': spec.anchor.value.canonical,
          'time_zone': spec.timeZone,
          'rrule': spec.rule.canonical,
        },
        'occurrences': occurrencesJson,
        'window': {'from': isoZ(from), 'to': isoZ(to)},
      };
    },
  ),
  McpTool(
    name: 'list_task_allocations',
    description:
        'List task allocations with optional filtering by task_id, occurrence_id, interval, and state. '
        'Useful for discovering allocation_id before reschedule or cancel.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'task_id': {
        'type': 'string',
        'description': 'Filter by parent task/todo sync id',
      },
      'occurrence_id': {
        'type': 'string',
        'description': 'Filter by recurring occurrence id',
      },
      'from': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
      'to': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
      'state': {
        'type': 'string',
        'enum': ['active', 'cancelledByUser', 'invalidatedByCompletion', 'any'],
        'description': 'Filter by allocation state (default: any)',
      },
      'space': {'type': 'string', 'description': 'Space slug, or "all" (default: session space + shared inbox)'},
      'limit': _limitSchema,
      'cursor': {'type': 'string'},
    }),
    handler: (ctx, args) async {
      final taskId = args['task_id'] as String?;
      final occurrenceId = args['occurrence_id'] as String?;
      final stateFilter = args['state'] as String? ?? 'any';
      DateTime? from;
      DateTime? to;
      if (args['from'] != null) {
        from = parseStrictUtc(args['from'], 'from');
      }
      if (args['to'] != null) {
        to = parseStrictUtc(args['to'], 'to');
      }
      if (from != null && to != null && !to.isAfter(from)) {
        throw mcpValidation('to must be after from');
      }
      final limit = _limitOf(args['limit']);
      final spaceCtx = await _spaceContextFor(ctx, args);
      final todoRows = await (ctx.db.select(ctx.db.records)..where(
            (r) =>
                r.userId.equals(ctx.userId) &
                r.type.equals(RecordType.todo.wireName),
          )).get();
      final todoSpaces = <String, String>{
        for (final todo in todoRows) todo.id: taskSpaceOfRecord(todo),
      };

      bool predicate(RecordRow row) {
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final parentSpace =
            todoSpaces[payload['todoSyncId'] as String? ?? ''] ??
                personalSpaceSlug;
        if (!spaceCtx.scope.allows(parentSpace)) return false;
        if (taskId != null && payload['todoSyncId'] != taskId) return false;
        if (occurrenceId != null && payload['occurrenceId'] != occurrenceId) {
          return false;
        }
        if (stateFilter != 'any' && payload['state'] != stateFilter) {
          return false;
        }
        if (from != null) {
          final endAt = DateTime.tryParse(payload['endAt'] as String? ?? '');
          if (endAt != null && !endAt.toUtc().isAfter(from)) return false;
        }
        if (to != null) {
          final startAt = DateTime.tryParse(
            payload['startAt'] as String? ?? '',
          );
          if (startAt != null && !startAt.toUtc().isBefore(to)) return false;
        }
        return true;
      }

      final collected = await _collect(
        ctx,
        type: RecordType.taskAllocation,
        cursor: args['cursor'] as String?,
        limit: limit,
        predicate: predicate,
      );
      return <String, Object?>{
        'allocations': [
          for (final row in collected.rows)
            <String, Object?>{
              ...allocationJson(row),
              'space':
                  todoSpaces[(jsonDecode(row.payloadJson)
                      as Map<String, dynamic>)['todoSyncId']] ??
                      personalSpaceSlug,
            },
        ],
        'next_cursor': collected.nextCursor,
        'has_more': collected.nextCursor != null,
        'session_space': ctx.space,
      };
    },
  ),
  McpTool(
    name: 'schedule_task',
    description:
        'Schedule a task or recurring task occurrence into a planned execution interval. '
        'Does not modify dueDate and does not create an Event. Rechecks conflicts at write time; '
        'pass allow_conflicts: true to override.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'task_id': _idSchema,
        'start': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
        'end': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
        'occurrence_id': {
          'type': ['string', 'null'],
          'description':
              'Required for recurring tasks, prohibited for ordinary tasks. '
              'Must be an exact canonical occurrenceId from list_task_occurrences.',
        },
        'allow_conflicts': {
          'type': 'boolean',
          'description':
              'Default false. If true, allows scheduling overlapping with existing events or allocations.',
        },
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if task is outside the default scope'},
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['task_id', 'start', 'end'],
    ),
    handler: (ctx, args) async {
      final replay = await _checkIdempotentReplay(
        ctx,
        idempotencyKey: args['idempotency_key'] as String?,
        requestArgs: args,
        type: RecordType.taskAllocation.wireName,
      );
      if (replay != null) {
        return <String, Object?>{
          'allocation': allocationJsonFromSyncRecord(replay.record),
          'op': await _opJson(replay.op),
        };
      }

      final taskId = args['task_id']! as String;
      final todoRow = await _requireVisible(
        ctx,
        id: taskId,
        type: 'todo',
        spaceArg: args['space'],
      );
      final todoPayload =
          jsonDecode(todoRow.payloadJson) as Map<String, dynamic>;
      if (todoPayload['status'] == 'COMPLETED') {
        throw mcpValidation(
          'cannot schedule a completed task',
          hint: 'Reopen the task before scheduling it.',
        );
      }
      if (todoPayload['status'] == 'CANCELLED') {
        throw mcpValidation(
          'cannot schedule a cancelled task',
          hint: 'Only open tasks can be scheduled.',
        );
      }

      final recurrence = TodoRecurrenceDto.fromTodoPayload(todoPayload);
      final isRecurring =
          todoPayload['rrule'] != null &&
          (todoPayload['rrule'] as String).isNotEmpty;
      final rawOccurrenceId = args['occurrence_id'] as String?;
      final occurrenceId = rawOccurrenceId?.trim().isEmpty == true
          ? null
          : rawOccurrenceId?.trim();

      if (isRecurring) {
        if (occurrenceId == null) {
          throw mcpValidation(
            'recurring task requires an explicit occurrence_id',
            hint:
                'Call list_task_occurrences to find available occurrence IDs for this series.',
          );
        }
        final spec = recurrence.spec;
        if (spec == null) {
          throw mcpValidation(
            'cannot schedule task with unknown or unsupported recurrence',
            hint:
                'Unknown legacy recurrence must be confirmed before scheduling.',
          );
        }
        parseIanaZone(spec.timeZone, 'time_zone');
        var valid = false;
        try {
          valid = isOccurrenceValidForSpec(spec, occurrenceId);
        } catch (_) {
          valid = false;
        }
        if (!valid) {
          throw mcpValidation(
            'occurrence_id "$occurrenceId" does not belong to the recurring series',
            hint:
                'Call list_task_occurrences to inspect canonical occurrence IDs.',
          );
        }
        final stateId = taskInstanceStateRecordId(todoRow.id, occurrenceId);
        final stateRow = await _findRow(
          ctx,
          stateId,
          type: RecordType.taskInstanceState.wireName,
        );
        if (stateRow != null && !stateRow.deleted) {
          final statePayload =
              jsonDecode(stateRow.payloadJson) as Map<String, dynamic>;
          final status = statePayload['status'];
          if (status == 'completed' || status == 'skipped') {
            throw mcpValidation(
              'cannot schedule a $status occurrence',
              hint: 'Choose a pending occurrence from list_task_occurrences.',
            );
          }
        }
      } else {
        if (occurrenceId != null) {
          throw mcpValidation(
            'ordinary task cannot specify occurrence_id',
            hint:
                'Omit occurrence_id when scheduling an ordinary non-recurring task.',
          );
        }
      }

      final start = parseStrictUtc(args['start'], 'start');
      final end = parseStrictUtc(args['end'], 'end');
      if (!end.isAfter(start)) {
        throw mcpValidation('end must be after start');
      }

      if (args['allow_conflicts'] != true) {
        final busy = await getBusyIntervals(
          ctx.db,
          userId: ctx.userId,
          from: start,
          to: end,
        );
        if (busy.isNotEmpty) {
          final conflicts = busy
              .map(
                (b) => <String, Object?>{
                  'start': isoZ(b.startAt),
                  'end': isoZ(b.endAt),
                  'sources': b.sources
                      .map(
                        (s) => <String, Object?>{
                          'type': s.type == BusyIntervalSource.taskAllocation
                              ? 'task_allocation'
                              : 'event',
                          'id': s.id,
                        },
                      )
                      .toList(),
                },
              )
              .toList();
          throw McpToolException(
            mcpCodeConflict,
            'schedule conflicts with existing busy intervals',
            hintConflict,
            details: {'conflicts': conflicts},
          );
        }
      }

      final now = ctx.now.toUtc();
      final fields = <String, Object?>{
        'todoSyncId': todoRow.id,
        if (occurrenceId != null) 'occurrenceId': occurrenceId,
        'startAt': isoZ(start),
        'endAt': isoZ(end),
        'state': TaskAllocationState.active.wireName,
        'createdAt': isoZ(now),
        'updatedAt': isoZ(now),
        'createdBy': 'agent',
        'lastModifiedBy': 'agent',
      };
      final result = await _writeChecked(
        ctx,
        recordId: newOpId(),
        type: RecordType.taskAllocation,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      final created = await _findRow(
        ctx,
        result.serverRecord!.id,
        type: RecordType.taskAllocation.wireName,
      );
      return <String, Object?>{
        'allocation': <String, Object?>{
          ...allocationJson(created!),
          'space': taskSpaceOfRecord(todoRow),
        },
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'reschedule_task_allocation',
    description:
        'Reschedule an active task allocation to a new interval. '
        'Rechecks conflicts at write time, excluding this allocation itself; '
        'pass allow_conflicts: true to override.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'allocation_id': _idSchema,
        'start': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
        'end': {'type': 'string', 'description': 'ISO 8601 UTC datetime'},
        'allow_conflicts': {
          'type': 'boolean',
          'description':
              'Default false. If true, allows scheduling overlapping with existing events or allocations.',
        },
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if allocation is outside the default scope'},
        'expected_rev': {'type': 'integer', 'minimum': 0, 'description': 'Fail with WRITE_CONFLICT unless the allocation is still at this revision'},
        'confirm': {'type': 'boolean', 'description': 'Acknowledge overwriting human edits or cross-space changes'},
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['allocation_id', 'start', 'end'],
    ),
    handler: (ctx, args) async {
      final replay = await _checkIdempotentReplay(
        ctx,
        idempotencyKey: args['idempotency_key'] as String?,
        requestArgs: args,
        type: RecordType.taskAllocation.wireName,
      );
      if (replay != null) {
        return <String, Object?>{
          'allocation': allocationJsonFromSyncRecord(replay.record),
          'op': await _opJson(replay.op),
        };
      }

      final allocationId = args['allocation_id']! as String;
      final row = await _requireVisible(
        ctx,
        id: allocationId,
        type: RecordType.taskAllocation.wireName,
        spaceArg: args['space'],
      );
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      _guardExpectedRev(args, row.rev);
      final parentSpace = await _allocationParentSpace(ctx, payload);
      if ((parentSpace != ctx.space || payload['lastModifiedBy'] == 'human') &&
          args['confirm'] != true &&
          !(args['expected_rev'] is int && args['expected_rev'] == row.rev)) {
        _requireConfirm(
          args,
          parentSpace != ctx.space
              ? 'rescheduling an allocation outside the session space ($parentSpace)'
              : 'rescheduling an allocation last modified by the human',
          details: {'parent_space': parentSpace, 'session_space': ctx.space, 'rev': row.rev},
        );
      }
      if (payload['state'] != TaskAllocationState.active.wireName) {
        throw mcpValidation(
          'only active task allocations can be rescheduled',
          hint:
              'The allocation has state "${payload['state']}" and cannot be rescheduled.',
        );
      }

      final start = parseStrictUtc(args['start'], 'start');
      final end = parseStrictUtc(args['end'], 'end');
      if (!end.isAfter(start)) {
        throw mcpValidation('end must be after start');
      }

      if (args['allow_conflicts'] != true) {
        final busy = await getBusyIntervals(
          ctx.db,
          userId: ctx.userId,
          from: start,
          to: end,
          excludeAllocationId: row.id,
        );
        if (busy.isNotEmpty) {
          final conflicts = busy
              .map(
                (b) => <String, Object?>{
                  'start': isoZ(b.startAt),
                  'end': isoZ(b.endAt),
                  'sources': b.sources
                      .map(
                        (s) => <String, Object?>{
                          'type': s.type == BusyIntervalSource.taskAllocation
                              ? 'task_allocation'
                              : 'event',
                          'id': s.id,
                        },
                      )
                      .toList(),
                },
              )
              .toList();
          throw McpToolException(
            mcpCodeConflict,
            'reschedule conflicts with existing busy intervals',
            hintConflict,
            details: {'conflicts': conflicts},
          );
        }
      }

      final now = ctx.now.toUtc();
      final fields = <String, Object?>{
        'startAt': isoZ(start),
        'endAt': isoZ(end),
        'updatedAt': isoZ(now),
        'lastModifiedBy': 'agent',
      };
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.taskAllocation,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      final updated = await _findRow(
        ctx,
        row.id,
        type: RecordType.taskAllocation.wireName,
      );
      return <String, Object?>{
        'allocation': <String, Object?>{
          ...allocationJson(updated!),
          'space': parentSpace,
        },
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'cancel_task_allocation',
    description:
        'Cancel an active task allocation (sets state to cancelledByUser). '
        'Does not physically delete the allocation, does not cancel the task, and does not alter sibling allocations.',
    readOnly: false,
    destructive: true,
    inputSchema: _objectSchema(
      {
        'allocation_id': _idSchema,
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if allocation is outside the default scope'},
        'expected_rev': {'type': 'integer', 'minimum': 0},
        'confirm': {'type': 'boolean', 'description': 'Required for destructive or cross-space cancellation'},
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['allocation_id'],
    ),
    handler: (ctx, args) async {
      final replay = await _checkIdempotentReplay(
        ctx,
        idempotencyKey: args['idempotency_key'] as String?,
        requestArgs: args,
        type: RecordType.taskAllocation.wireName,
      );
      if (replay != null) {
        return <String, Object?>{
          'allocation': allocationJsonFromSyncRecord(replay.record),
          'cancelled': true,
          'op': await _opJson(replay.op),
        };
      }

      final allocationId = args['allocation_id']! as String;
      final row = await _requireVisible(
        ctx,
        id: allocationId,
        type: RecordType.taskAllocation.wireName,
        spaceArg: args['space'],
      );
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      _guardExpectedRev(args, row.rev);
      final parentSpace = await _allocationParentSpace(ctx, payload);
      final destructiveOutsideOwnLane =
          parentSpace != ctx.space || payload['createdBy'] != 'agent';
      if (destructiveOutsideOwnLane && args['confirm'] != true) {
        _requireConfirm(
          args,
          parentSpace != ctx.space
              ? 'cancelling an allocation outside the session space ($parentSpace)'
              : 'cancelling an allocation not created by the agent',
          details: {'parent_space': parentSpace, 'session_space': ctx.space, 'rev': row.rev},
        );
      }
      if (payload['state'] != TaskAllocationState.active.wireName) {
        throw mcpValidation(
          'only active task allocations can be cancelled',
          hint:
              'The allocation has state "${payload['state']}" and cannot be cancelled.',
        );
      }

      final now = ctx.now.toUtc();
      final fields = <String, Object?>{
        'state': TaskAllocationState.cancelledByUser.wireName,
        'updatedAt': isoZ(now),
        'lastModifiedBy': 'agent',
      };
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.taskAllocation,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      final updated = await _findRow(
        ctx,
        row.id,
        type: RecordType.taskAllocation.wireName,
      );
      return <String, Object?>{
        'allocation': <String, Object?>{
          ...allocationJson(updated!),
          'space': parentSpace,
        },
        'cancelled': true,
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'list_tags',
    description:
        'List tags as entities (name, colour, how many records carry them). '
        'Pass a name to create_task/update_task/event tools to attach one — the '
        'tag record is created on demand.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({}),
    handler: (ctx, args) async {
      final tags = await listTags(ctx.db, ctx.userId);
      return <String, Object?>{'tags': tags, 'count': tags.length};
    },
  ),
  McpTool(
    name: 'list_spaces',
    description:
        'List the explicit spaces tasks can live in: built-in personal and shared inbox, plus '
        'human-created project spaces. The current session default space is identified; '
        'task tools can target a space explicitly with the space argument.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({}),
    handler: (ctx, args) async {
      final registry = await loadSpaceRegistry(ctx.db, ctx.userId);
      final rows = await (ctx.db.select(ctx.db.records)..where(
            (r) =>
                r.userId.equals(ctx.userId) &
                r.type.equals(RecordType.todo.wireName) &
                r.deleted.equals(false),
          )).get();
      final counts = <String, int>{};
      for (final row in rows) {
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        if (payload['deletedAt'] != null) continue;
        final status = payload['status'] ?? 'NEEDS-ACTION';
        if (status == 'COMPLETED' || status == 'CANCELLED') continue;
        final slug = taskSpaceOfPayload(payload);
        counts[slug] = (counts[slug] ?? 0) + 1;
      }
      return <String, Object?>{
        'spaces': [
          for (final space in registry.spaces)
            spaceJson(space, sessionSpace: ctx.space, counts: counts),
        ],
        'count': registry.spaces.length,
        'session_space': ctx.space,
        'session_space_known': registry.contains(ctx.space),
        'shared_space': sharedSpaceSlug,
        'default_read_scope': [ctx.space, sharedSpaceSlug],
        'note':
            'Events and calendars are shared across all spaces. Tasks and task allocations '
            'are scoped by their space field; by default tools read the session space plus '
            'shared, and accept space: "<slug>" or (for reads) space: "all". Project spaces '
            'are managed by the human in the DaySpark app; agents cannot create, rename, '
            'delete or move spaces/tasks between spaces.',
      };
    },
  ),
  McpTool(
    name: 'list_calendars',
    description:
        'List the calendars records live in. Use a name from here as the '
        '`calendar` argument of create/update tools; without one, new records '
        'go to the Default Calendar.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({}),
    handler: (ctx, args) async {
      final calendars = await listCalendars(ctx.db, ctx.userId);
      return <String, Object?>{
        'calendars': calendars,
        'count': calendars.length,
      };
    },
  ),
  McpTool(
    name: 'search',
    description:
        'Case-insensitive search over title and description of events and/or tasks.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'query': {'type': 'string', 'minLength': 1},
      'kind': {
        'type': 'string',
        'enum': ['event', 'task', 'all'],
      },
      'space': {'type': 'string', 'description': 'Space slug, or "all" (default: session space + shared inbox)'},
      'limit': _limitSchema,
      'cursor': {'type': 'string'},
    }),
    handler: (ctx, args) async {
      final query = (args['query']! as String).trim();
      if (query.isEmpty) {
        throw mcpValidation(
          'query must not be blank',
          hint: 'Search for a word that appears in the title or description.',
        );
      }
      final kind = args['kind'] as String? ?? 'all';
      final limit = _limitOf(args['limit']);
      final type = switch (kind) {
        'event' => RecordType.event,
        'task' => RecordType.todo,
        _ => null,
      };
      final spaceCtx = await _spaceContextFor(ctx, args);
      final collected = await _collect(
        ctx,
        type: type,
        search: query,
        cursor: args['cursor'] as String?,
        limit: limit,
        predicate: (row) {
          if (row.type == 'event') return true;
          if (row.type == 'todo') {
            return spaceCtx.scope.allows(taskSpaceOfRecord(row));
          }
          return false;
        },
      );
      final extras = await _relationsForPage(ctx, collected.rows);
      final results = <Map<String, Object?>>[];
      for (final row in collected.rows) {
        if (row.type == 'event') {
          results.add({
            'kind': 'event',
            ...eventJson(row, relations: extras.events),
          });
        } else {
          results.add({
            'kind': 'task',
            ...taskJson(row, relations: extras.todos, now: ctx.now),
          });
        }
      }
      return <String, Object?>{
        'results': results,
        'count': results.length,
        'next_cursor': collected.nextCursor,
        'has_more': collected.nextCursor != null,
        'session_space': ctx.space,
      };
    },
  ),
  McpTool(
    name: 'find_free_time',
    description:
        'Find the earliest free slots in a window. Busy time includes expanded '
        'calendar events and effective task allocations; working defaults '
        '09:00-18:00 Mon-Fri in the given IANA timezone; '
        'returns up to 10 slots.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'from': {'type': 'string'},
        'to': {'type': 'string'},
        'duration_minutes': {'type': 'integer', 'minimum': 1, 'maximum': 1440},
        'timezone': {'type': 'string'},
        'working_hours_start': {
          'type': 'string',
          'description': 'HH:MM local (default 09:00)',
        },
        'working_hours_end': {
          'type': 'string',
          'description': 'HH:MM local (default 18:00)',
        },
        'working_days': {
          'type': 'array',
          'items': {
            'type': 'string',
            'enum': ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'],
          },
          'minItems': 1,
          'maxItems': 7,
        },
      },
      required: ['from', 'to', 'duration_minutes', 'timezone'],
    ),
    handler: (ctx, args) async {
      final from = parseStrictUtc(args['from'], 'from');
      final to = parseStrictUtc(args['to'], 'to');
      _checkWindow(from, to, 'find_free_time');
      final durationMinutes = args['duration_minutes']! as int;
      final duration = Duration(minutes: durationMinutes);
      if (duration > to.difference(from)) {
        throw mcpValidation(
          'duration_minutes ($durationMinutes) is longer than the window',
          hint: 'Pick a duration that fits inside [from, to).',
        );
      }
      final timezone = parseIanaZone(args['timezone'], 'timezone');
      final location = ianaLocation(timezone);

      (int, int) parseHours(Object? raw, String field) {
        final text = raw as String? ?? '';
        final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(text);
        if (match == null) {
          throw mcpValidation('$field must be HH:MM (24h), e.g. 09:00');
        }
        final hour = int.parse(match.group(1)!);
        final minute = int.parse(match.group(2)!);
        if (hour > 23 || minute > 59) {
          throw mcpValidation('$field is not a valid time of day: $text');
        }
        return (hour, minute);
      }

      final (startHour, startMinute) = parseHours(
        args['working_hours_start'],
        'working_hours_start',
      );
      final (endHour, endMinute) = parseHours(
        args['working_hours_end'],
        'working_hours_end',
      );
      if (endHour < startHour ||
          (endHour == startHour && endMinute <= startMinute)) {
        throw mcpValidation(
          'working_hours_end must be after working_hours_start',
        );
      }
      const dayCodes = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
      final rawDays =
          (args['working_days'] as List?)?.cast<String>().toSet() ??
          {'MO', 'TU', 'WE', 'TH', 'FR'};
      final workingDayNumbers = <int>{
        for (final code in rawDays) dayCodes.indexOf(code) + 1,
      };

      final merged = await getBusyIntervals(
        ctx.db,
        userId: ctx.userId,
        from: from,
        to: to,
      );

      final slots = <Map<String, Object?>>[];
      final fromLocal = tz.TZDateTime.from(from, location);
      final toLocal = tz.TZDateTime.from(to, location);
      var day = tz.TZDateTime(
        location,
        fromLocal.year,
        fromLocal.month,
        fromLocal.day,
      );
      final lastDay = tz.TZDateTime(
        location,
        toLocal.year,
        toLocal.month,
        toLocal.day,
      );
      while (!day.isAfter(lastDay) && slots.length < 10) {
        if (workingDayNumbers.contains(day.weekday)) {
          final workStart = tz.TZDateTime(
            location,
            day.year,
            day.month,
            day.day,
            startHour,
            startMinute,
          ).toUtc();
          final workEnd = tz.TZDateTime(
            location,
            day.year,
            day.month,
            day.day,
            endHour,
            endMinute,
          ).toUtc();
          final windowStart = workStart.isBefore(from) ? from : workStart;
          final windowEnd = workEnd.isAfter(to) ? to : workEnd;
          var cursor = windowStart;
          for (final interval in merged) {
            if (slots.length >= 10) {
              break;
            }
            if (!interval.endAt.isAfter(windowStart) ||
                !interval.startAt.isBefore(windowEnd)) {
              continue;
            }
            if (interval.startAt.isAfter(cursor)) {
              final gapEnd = interval.startAt.isBefore(windowEnd)
                  ? interval.startAt
                  : windowEnd;
              _fillSlots(slots, cursor, gapEnd, duration);
            }
            if (interval.endAt.isAfter(cursor)) {
              cursor = interval.endAt;
            }
            if (!cursor.isBefore(windowEnd)) {
              break;
            }
          }
          if (cursor.isBefore(windowEnd)) {
            _fillSlots(slots, cursor, windowEnd, duration);
          }
        }
        day = tz.TZDateTime(location, day.year, day.month, day.day + 1);
      }

      return <String, Object?>{
        'slots': slots,
        'timezone': timezone,
        'duration_minutes': durationMinutes,
        'window': {'from': isoZ(from), 'to': isoZ(to)},
      };
    },
  ),
  McpTool(
    name: 'list_trash',
    description:
        'Browse the recycle bin: soft-trashed (deletedAt) and tombstoned records. Read-only.',
    readOnly: true,
    destructive: false,
    inputSchema: _objectSchema({
      'kind': {
        'type': 'string',
        'enum': ['event', 'task', 'all'],
      },
      'space': {'type': 'string', 'description': 'Space slug, or "all" (default: session space + shared inbox)'},
      'limit': _limitSchema,
      'cursor': {'type': 'string'},
    }),
    handler: (ctx, args) async {
      final kind = args['kind'] as String? ?? 'all';
      final limit = _limitOf(args['limit'], fallback: _maxListLimit);
      final type = switch (kind) {
        'event' => RecordType.event,
        'task' => RecordType.todo,
        _ => null,
      };
      final spaceCtx = await _spaceContextFor(ctx, args);
      final collected = await _collect(
        ctx,
        type: type,
        trashedOnly: true,
        cursor: args['cursor'] as String?,
        limit: limit,
        predicate: (row) {
          if (row.type == 'event') return true;
          if (row.type == 'todo') {
            return spaceCtx.scope.allows(taskSpaceOfRecord(row));
          }
          return false;
        },
      );
      final extras = await _relationsForPage(ctx, collected.rows);
      final items = <Map<String, Object?>>[];
      for (final row in collected.rows) {
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final trashedAt =
            _payloadIso(payload['deletedAt']) ?? isoZ(row.serverTs);
        if (row.type == 'event') {
          items.add({
            'id': row.id,
            'kind': 'event',
            ...eventJson(row, relations: extras.events),
            'trashed_at': trashedAt,
          });
        } else {
          items.add({
            'id': row.id,
            'kind': 'task',
            ...taskJson(row, relations: extras.todos, now: ctx.now),
            'trashed_at': trashedAt,
          });
        }
      }
      return <String, Object?>{
        'items': items,
        'count': items.length,
        'next_cursor': collected.nextCursor,
        'has_more': collected.nextCursor != null,
        'session_space': ctx.space,
      };
    },
  ),
  McpTool(
    name: 'create_event',
    description:
        'Create a calendar event. Datetimes are ISO 8601 with explicit timezone; '
        'recurrence is a structured object.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'title': {'type': 'string', 'minLength': 1},
        'start': {'type': 'string'},
        'end': {'type': 'string'},
        'timezone': {'type': 'string'},
        'all_day': {'type': 'boolean'},
        'description': {
          'type': ['string', 'null'],
        },
        'location': {
          'type': ['string', 'null'],
        },
        'tags': {
          'type': 'array',
          'items': {'type': 'string', 'minLength': 1},
        },
        'calendar': {
          'type': ['integer', 'string', 'null'],
        },
        'reminder': {
          'type': ['string', 'null'],
        },
        'recurrence': recurrenceSchema(),
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['title', 'start', 'end'],
    ),
    handler: (ctx, args) async {
      final title = _requireTitle(args['title'], 'title');
      final start = parseStrictUtc(args['start'], 'start');
      final end = parseStrictUtc(args['end'], 'end');
      if (!end.isAfter(start)) {
        throw mcpValidation('end must be after start');
      }
      if (args['timezone'] != null) {
        parseIanaZone(args['timezone'], 'timezone');
      }
      final rrule = args['recurrence'] == null
          ? null
          : parseRruleStructured(args['recurrence'], 'recurrence');
      final reminder = args['reminder'] == null
          ? null
          : parseStrictUtc(args['reminder'], 'reminder');
      final now = ctx.now.toUtc();
      _validateOneShotReminder(
        reminder: reminder,
        now: now,
        isRecurring: rrule != null && rrule.isNotEmpty,
      );
      final calendar = args['calendar'];
      final calendarSyncId = await resolveCalendarSyncId(
        ctx.db,
        ctx.userId,
        calendar is String ? calendar : null,
      );
      final fields = _eventPayloadCreate(
        title: title,
        start: start,
        end: end,
        now: now,
        allDay: args['all_day'] == true,
        description: args['description'],
        location: args['location'],
        rrule: rrule,
        calendarId: calendar,
        calendarSyncId: calendarSyncId,
        timezone: args['timezone'] as String?,
      );
      final result = await _writeChecked(
        ctx,
        recordId: newOpId(),
        type: RecordType.event,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      // An idempotent replay carries the FIRST call's record id — always
      // resolve through the op result, never through a freshly generated id.
      final created = await _findRow(
        ctx,
        result.serverRecord!.id,
        type: 'event',
      );
      if (args['tags'] is List) {
        await replaceTags(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'event',
          parentSyncId: created!.id,
          names: (args['tags'] as List).whereType<String>(),
        );
      }
      if (reminder != null) {
        await replaceReminder(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'event',
          parentSyncId: created!.id,
          triggerTime: reminder,
        );
      }
      return <String, Object?>{
        'event': await _eventJsonFor(ctx, created!),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'update_event',
    description:
        'PATCH an event: only the fields you pass are changed; pass null to clear '
        'description/location/recurrence.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'event_id': _idSchema,
        'title': {'type': 'string', 'minLength': 1},
        'start': {'type': 'string'},
        'end': {'type': 'string'},
        'timezone': {'type': 'string'},
        'all_day': {'type': 'boolean'},
        'description': {
          'type': ['string', 'null'],
        },
        'location': {
          'type': ['string', 'null'],
        },
        'tags': {
          'type': ['array', 'null'],
          'items': {'type': 'string', 'minLength': 1},
        },
        'calendar': {
          'type': ['integer', 'string', 'null'],
        },
        'reminder': {
          'type': ['string', 'null'],
        },
        'recurrence': recurrenceSchema(),
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['event_id'],
    ),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['event_id']! as String,
        type: 'event',
      );
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      final now = ctx.now.toUtc();
      final fields = <String, Object?>{};

      if (args.containsKey('title')) {
        fields['summary'] = _requireTitle(args['title'], 'title');
      }
      DateTime? start;
      if (args.containsKey('start')) {
        start = parseStrictUtc(args['start'], 'start');
        fields['startDt'] = isoZ(start);
      }
      DateTime? end;
      if (args.containsKey('end')) {
        end = parseStrictUtc(args['end'], 'end');
        fields['endDt'] = isoZ(end);
      }
      final effectiveStart =
          start ??
          (payload['startDt'] == null
              ? null
              : DateTime.tryParse(payload['startDt'] as String));
      final effectiveEnd =
          end ??
          (payload['endDt'] == null
              ? null
              : DateTime.tryParse(payload['endDt'] as String));
      if (effectiveStart != null && effectiveEnd != null) {
        if (!effectiveEnd.toUtc().isAfter(effectiveStart.toUtc())) {
          throw mcpValidation('end must be after start');
        }
      }
      if (args.containsKey('timezone')) {
        parseIanaZone(args['timezone'], 'timezone');
        fields['timezone'] = args['timezone'];
      }
      if (args.containsKey('all_day')) {
        fields['isAllDay'] = args['all_day'];
      }
      if (args.containsKey('description')) {
        fields['description'] = args['description'];
      }
      if (args.containsKey('location')) {
        fields['location'] = args['location'];
      }
      if (args.containsKey('recurrence')) {
        fields['rrule'] = args['recurrence'] == null
            ? null
            : parseRruleStructured(args['recurrence'], 'recurrence');
      }
      if (args.containsKey('calendar')) {
        final calendar = args['calendar'];
        if (calendar is String) {
          fields['calendarSyncId'] = await resolveCalendarSyncId(
            ctx.db,
            ctx.userId,
            calendar,
          );
          fields['calendarId'] = null;
        } else {
          fields['calendarId'] = calendar;
          fields['calendarSyncId'] = null;
        }
      }
      final reminderArg = args.containsKey('reminder')
          ? (args['reminder'] == null
                ? null
                : parseStrictUtc(args['reminder'], 'reminder'))
          : const _Absent();
      final effectiveEventRrule = fields.containsKey('rrule')
          ? fields['rrule']
          : payload['rrule'];
      if (reminderArg is DateTime) {
        _validateOneShotReminder(
          reminder: reminderArg,
          now: now,
          isRecurring:
              effectiveEventRrule is String && effectiveEventRrule.isNotEmpty,
        );
      }
      final replaceTagsRequested = args.containsKey('tags');
      if (fields.isEmpty && !replaceTagsRequested && reminderArg is _Absent) {
        throw mcpValidation(
          'no updatable fields supplied',
          hint:
              'Pass at least one of title, start, end, description, location, tags, calendar, reminder, recurrence, all_day.',
        );
      }
      fields['updatedAt'] = isoZ(now);
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.event,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      if (replaceTagsRequested) {
        await replaceTags(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'event',
          parentSyncId: row.id,
          names: args['tags'] is List
              ? (args['tags'] as List).whereType<String>()
              : const <String>[],
        );
      }
      if (reminderArg is! _Absent) {
        await replaceReminder(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'event',
          parentSyncId: row.id,
          triggerTime: reminderArg as DateTime?,
        );
      }
      final updated = await _findRow(ctx, row.id, type: 'event');
      return <String, Object?>{
        'event': await _eventJsonFor(ctx, updated!),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'trash_event',
    description:
        'Move an event to the recycle bin (soft delete via deletedAt — restorable in the app). '
        'Not a permanent delete.',
    readOnly: false,
    destructive: true,
    inputSchema: _objectSchema({'event_id': _idSchema}, required: ['event_id']),
    handler: (ctx, args) async {
      final row = await _findRow(
        ctx,
        args['event_id']! as String,
        type: 'event',
      );
      if (row == null) {
        throw McpToolException(
          mcpCodeEventNotFound,
          'event not found: ${args['event_id']}',
          hintEventNotFound,
        );
      }
      if (_trashed(row)) {
        return <String, Object?>{
          'event': await _eventJsonFor(ctx, row),
          'trashed': true,
          'changed': false,
        };
      }
      final now = ctx.now.toUtc();
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.event,
        fields: {'deletedAt': isoZ(now), 'updatedAt': isoZ(now)},
        requestArgs: args,
      );
      final updated = await _findRow(ctx, row.id, type: 'event');
      return <String, Object?>{
        'event': await _eventJsonFor(ctx, updated!),
        'trashed': true,
        'changed': true,
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'create_task',
    description:
        'Create a task. due is ISO 8601 with explicit timezone. tags become tag '
        'entities, reminder becomes a reminder record, and calendar takes a name '
        'from list_calendars. Supports startDate, parent_id and structured '
        'recurrence. The task goes into the session space unless space is passed '
        'explicitly. Tasks written by agents carry the reserved Agent tag and '
        'record created_by/last_modified_by = agent; a parent_id must belong to '
        'the same target space.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'title': {'type': 'string', 'minLength': 1},
        'due': {'type': 'string'},
        'start_date': {'type': 'string'},
        'priority': {'type': 'integer', 'minimum': 0, 'maximum': 9},
        'effort_minutes': {
          'type': ['integer', 'null'],
          'minimum': 0,
        },
        'ai_autonomy': {
          'type': ['string', 'null'],
          'description':
              'Whether an AI agent can finish this task alone: '
              '"$aiAutonomyAutonomous" (AI can finish it), '
              '"$aiAutonomyHumanRequired" (human must take part), or null '
              '(not judged; clears ai_autonomy_reason too).',
        },
        'ai_autonomy_reason': {
          'type': ['string', 'null'],
          'maxLength': aiAutonomyReasonMaxLength,
          'description':
              'One-line reason for the judgement (at most '
              '$aiAutonomyReasonMaxLength characters). Forced to null when '
              'ai_autonomy is null.',
        },
        'description': {
          'type': ['string', 'null'],
        },
        'tags': {
          'type': 'array',
          'items': {'type': 'string', 'minLength': 1},
        },
        'calendar': {
          'type': ['integer', 'string', 'null'],
        },
        'parent_id': {
          'type': ['string', 'null'],
        },
        'reminder': {
          'type': ['string', 'null'],
        },
        'recurrence': recurrenceSchema(),
        'space': {'type': 'string', 'description': 'Target space slug (default: session space). Must already exist.'},
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['title'],
    ),
    handler: (ctx, args) async {
      final title = _requireTitle(args['title'], 'title');
      final spaceCtx = await _spaceContextFor(ctx, args, allowAll: false);
      final targetSpace = spaceCtx.scope.explicitSpace ?? ctx.space;
      final parsedDue = args['due'] == null
          ? null
          : _parseTaskDue(args['due'], 'due');
      final due = parsedDue?.instant;
      final startDate = args['start_date'] == null
          ? null
          : parseStrictUtc(args['start_date'], 'start_date');
      final reminder = args['reminder'] == null
          ? null
          : parseStrictUtc(args['reminder'], 'reminder');
      final rrule = args['recurrence'] == null
          ? null
          : parseRruleStructured(args['recurrence'], 'recurrence');
      final aiAutonomy = _parseAiAutonomy(args['ai_autonomy'], 'ai_autonomy');
      final aiAutonomyReason = aiAutonomy == null
          ? null
          : _parseAiAutonomyReason(
              args['ai_autonomy_reason'],
              'ai_autonomy_reason',
            );
      final parentId = args['parent_id'] as String?;
      if (parentId != null) {
        final parent = await _findRow(ctx, parentId, type: 'todo');
        if (parent == null || _trashed(parent)) {
          throw McpToolException(
            mcpCodeTaskNotFound,
            'parent task not found: $parentId',
            hintTaskNotFound,
          );
        }
        requireTaskSpaceAccess(
          parent,
          TaskSpaceScope(
            sessionSpace: ctx.space,
            explicitSpace: targetSpace,
            all: false,
            allowed: {targetSpace},
          ),
          spaceCtx.registry,
          subject: 'parent task $parentId',
        );
        await _rejectTaskParentCycle(
          ctx,
          taskId: newOpId(),
          parentId: parentId,
        );
      }
      final calendar = args['calendar'];
      final calendarSyncId = await resolveCalendarSyncId(
        ctx.db,
        ctx.userId,
        calendar is String ? calendar : null,
      );

      final now = ctx.now.toUtc();
      _validateOneShotReminder(
        reminder: reminder,
        now: now,
        isRecurring: rrule != null && rrule.isNotEmpty,
      );
      final fields = _taskPayloadCreate(
        title: title,
        now: now,
        due: due,
        dueHasTime: parsedDue?.hasTime,
        startDate: startDate,
        priority: args['priority'] as int?,
        description: args['description'],
        calendarId: calendar,
        calendarSyncId: calendarSyncId,
        parentSyncId: parentId,
        rrule: rrule,
        effortMinutes: args['effort_minutes'] as int?,
        aiAutonomy: aiAutonomy,
        aiAutonomyReason: aiAutonomyReason,
        space: targetSpace,
      );
      final result = await _writeChecked(
        ctx,
        recordId: newOpId(),
        type: RecordType.todo,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      final created = await _findRow(
        ctx,
        result.serverRecord!.id,
        type: 'todo',
      );
      // §23: tags and reminders are records in their own right. They are
      // written after the task exists because both point at its record id.
      // Even without caller tags, replaceTags keeps the reserved Agent tag.
      await replaceTags(
        ctx.db,
        ctx.userId,
        ctx.notifySeq,
        parentType: 'todo',
        parentSyncId: created!.id,
        names: args['tags'] is List
            ? (args['tags'] as List).whereType<String>()
            : const <String>[],
      );
      if (reminder != null) {
        await replaceReminder(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'todo',
          parentSyncId: created.id,
          triggerTime: reminder,
        );
      }
      return <String, Object?>{
        'task': await _taskJsonFor(ctx, created),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'update_task',
    description:
        'PATCH a task: only the fields you pass are changed; pass null to clear '
        'due/description. Use complete_task/reopen_task for status. Does not '
        'move a task between spaces. Editing a task last modified by the human '
        'requires confirm: true or a matching expected_rev.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'task_id': _idSchema,
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if task is outside the default scope'},
        'expected_rev': {'type': 'integer', 'minimum': 0, 'description': 'Fail with WRITE_CONFLICT unless the task is still at this revision'},
        'confirm': {'type': 'boolean', 'description': 'Acknowledge overwriting edits last modified by the human'},
        'title': {'type': 'string', 'minLength': 1},
        'due': {
          'type': ['string', 'null'],
        },
        'start_date': {
          'type': ['string', 'null'],
        },
        'priority': {
          'type': ['integer', 'null'],
          'minimum': 0,
          'maximum': 9,
        },
        'effort_minutes': {
          'type': ['integer', 'null'],
          'minimum': 0,
        },
        'ai_autonomy': {
          'type': ['string', 'null'],
          'description':
              'Whether an AI agent can finish this task alone: '
              '"$aiAutonomyAutonomous", "$aiAutonomyHumanRequired", or null '
              '(clear the judgement and its reason).',
        },
        'ai_autonomy_reason': {
          'type': ['string', 'null'],
          'maxLength': aiAutonomyReasonMaxLength,
          'description':
              'One-line reason for the judgement (at most '
              '$aiAutonomyReasonMaxLength characters). Forced to null when the '
              'judgement is null.',
        },
        'description': {
          'type': ['string', 'null'],
        },
        'tags': {
          'type': ['array', 'null'],
          'items': {'type': 'string', 'minLength': 1},
        },
        'calendar': {
          'type': ['integer', 'string', 'null'],
        },
        'parent_id': {
          'type': ['string', 'null'],
        },
        'reminder': {
          'type': ['string', 'null'],
        },
        'recurrence': recurrenceSchema(),
        'idempotency_key': {'type': 'string', 'minLength': 1, 'maxLength': 128},
      },
      required: ['task_id'],
    ),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['task_id']! as String,
        type: 'todo',
        spaceArg: args['space'],
      );
      final currentPayload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      _guardHumanEdit(args, currentPayload, row.rev);
      final now = ctx.now.toUtc();
      final fields = <String, Object?>{};
      if (args.containsKey('title')) {
        fields['summary'] = _requireTitle(args['title'], 'title');
      }
      if (args.containsKey('due')) {
        if (args['due'] == null) {
          fields['dueDate'] = null;
          fields['dueHasTime'] = null;
        } else {
          final parsedDue = _parseTaskDue(args['due'], 'due');
          fields['dueDate'] = isoZ(parsedDue.instant);
          fields['dueHasTime'] = parsedDue.hasTime;
        }
      }
      if (args.containsKey('start_date')) {
        fields['startDate'] = args['start_date'] == null
            ? null
            : isoZ(parseStrictUtc(args['start_date'], 'start_date'));
      }
      if (args.containsKey('priority')) {
        fields['priority'] = args['priority'] ?? 0;
      }
      if (args.containsKey('effort_minutes')) {
        final effort = args['effort_minutes'] as int?;
        fields['effortMinutes'] = effort != null && effort > 0 ? effort : null;
      }
      if (args.containsKey('ai_autonomy')) {
        final autonomy = _parseAiAutonomy(args['ai_autonomy'], 'ai_autonomy');
        fields['aiAutonomy'] = autonomy;
        if (autonomy == null) {
          // A null judgement always clears its reason in the same write.
          fields['aiAutonomyReason'] = null;
        }
      }
      if (args.containsKey('ai_autonomy_reason')) {
        final reason = _parseAiAutonomyReason(
          args['ai_autonomy_reason'],
          'ai_autonomy_reason',
        );
        // When ai_autonomy is cleared in the same call the reason stays null.
        // A reason-only update keeps the current judgement; if that judgement
        // is null the record writer forces the reason to null as well.
        fields['aiAutonomyReason'] =
            fields.containsKey('aiAutonomy') && fields['aiAutonomy'] == null
            ? null
            : reason;
      }
      if (args.containsKey('description')) {
        fields['description'] = args['description'];
      }
      if (args.containsKey('calendar')) {
        final calendar = args['calendar'];
        if (calendar is String) {
          fields['calendarSyncId'] = await resolveCalendarSyncId(
            ctx.db,
            ctx.userId,
            calendar,
          );
          fields['calendarId'] = null;
        } else {
          fields['calendarId'] = calendar;
          fields['calendarSyncId'] = null;
        }
      }
      if (args.containsKey('parent_id')) {
        final parentId = args['parent_id'] as String?;
        if (parentId != null) {
          final parent = await _findRow(ctx, parentId, type: 'todo');
          if (parent == null || _trashed(parent)) {
            throw McpToolException(
              mcpCodeTaskNotFound,
              'parent task not found: $parentId',
              hintTaskNotFound,
            );
          }
          final targetSpace = taskSpaceOfRecord(row);
          final parentSpace = taskSpaceOfRecord(parent);
          if (parentSpace != targetSpace) {
            throw McpToolException(
              mcpCodeSpaceScope,
              'parent task $parentId belongs to space "$parentSpace", but the task belongs to "$targetSpace"',
              'Subtasks must stay in the same space as their parent.',
              details: {'task_space': targetSpace, 'parent_space': parentSpace},
            );
          }
          await _rejectTaskParentCycle(
            ctx,
            taskId: row.id,
            parentId: parentId,
          );
        }
        fields['parentSyncId'] = parentId;
      }
      final reminderArg = args.containsKey('reminder')
          ? (args['reminder'] == null
                ? null
                : parseStrictUtc(args['reminder'], 'reminder'))
          : const _Absent();
      final replaceTagsRequested = args.containsKey('tags');
      if (args.containsKey('recurrence')) {
        fields['rrule'] = args['recurrence'] == null
            ? null
            : parseRruleStructured(args['recurrence'], 'recurrence');
      }
      final effectiveTaskRrule = fields.containsKey('rrule')
          ? fields['rrule']
          : currentPayload['rrule'];
      if (reminderArg is DateTime) {
        _validateOneShotReminder(
          reminder: reminderArg,
          now: now,
          isRecurring:
              effectiveTaskRrule is String && effectiveTaskRrule.isNotEmpty,
        );
      }
      if (fields.isEmpty && !replaceTagsRequested && reminderArg is _Absent) {
        throw mcpValidation(
          'no updatable fields supplied',
          hint:
              'Pass at least one of title, due, start_date, priority, effort_minutes, ai_autonomy, ai_autonomy_reason, description, tags, calendar, parent_id, reminder, recurrence.',
        );
      }
      _syncRecurrenceForTodoUpdate(
        currentPayload: currentPayload,
        fields: fields,
      );
      fields['updatedAt'] = isoZ(now);
      fields['lastModifiedBy'] = 'agent';
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.todo,
        fields: fields,
        requestArgs: args,
        idempotencyKey: args['idempotency_key'] as String?,
      );
      if (replaceTagsRequested) {
        await replaceTags(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'todo',
          parentSyncId: row.id,
          names: args['tags'] is List
              ? (args['tags'] as List).whereType<String>()
              : const <String>[],
        );
      }
      if (reminderArg is! _Absent) {
        await replaceReminder(
          ctx.db,
          ctx.userId,
          ctx.notifySeq,
          parentType: 'todo',
          parentSyncId: row.id,
          triggerTime: reminderArg as DateTime?,
        );
      }
      final updated = await _findRow(ctx, row.id, type: 'todo');
      return <String, Object?>{
        'task': await _taskJsonFor(ctx, updated!),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'complete_task',
    description:
        'Complete an ordinary task, or one recurring task instance identified by '
        'occurrence_id. If the task holds an active lease, pass the matching '
        'claim_token (or confirm: true / force: true to override). Supplying '
        'actual_minutes records accurate execution duration for efficiency stats.',
    readOnly: false,
    destructive: false,
    inputSchema: completeTaskInputSchema(),
    handler: (ctx, args) async {
      final now = ctx.now.toUtc();
      final suppliedToken = _parseClaimTokenOptional(args['claim_token']);
      final actualMinutes = _parseActualMinutesOptional(args['actual_minutes']);
      final outcomeNotes = _parseOutcomeNotesOptional(args['outcome_notes']);
      final agentName = _parseAgentNameOptional(args['agent_name']);
      final modelId = _parseModelIdOptional(args['model_id']);
      final override = args['confirm'] == true || args['force'] == true;

      int? pendingSeq;
      void captureNotify(String u, int s) {
        if (pendingSeq == null || s > pendingSeq!) pendingSeq = s;
      }

      final response = await ctx.db.transaction(() async {
        final row = await _requireVisible(
          ctx,
          id: args['task_id']! as String,
          type: 'todo',
          spaceArg: args['space'],
        );
        _guardExpectedRev(args, row.rev);
        final taskPayload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        if (taskPayload['rrule'] != null) {
          final occurrenceId = _requireValidOccurrenceId(
            taskPayload,
            args['occurrence_id'],
            action: 'complete',
            rejectLegacyCompletedSeries: true,
          );
          final state = TaskInstanceStatePayload(
            todoSyncId: row.id,
            occurrenceId: occurrenceId,
            status: 'completed',
            completedAt: now,
            updatedAt: now,
          );
          final result = await _writeCheckedWithNotify(
            ctx,
            notify: captureNotify,
            recordId: taskInstanceStateRecordId(row.id, occurrenceId),
            type: RecordType.taskInstanceState,
            fields: state.toJson(),
            requestArgs: args,
          );
          return <String, Object?>{
            'task_id': row.id,
            'occurrence_id': occurrenceId,
            'status': 'completed',
            'space': taskSpaceOfRecord(row),
            'completed_at': isoZ(now),
            'op': await _opJson(result),
          };
        }

        final currentAgent = normalizeAgentNameRead(
          taskPayload['claimedByAgent'],
        );
        final currentToken = normalizeClaimTokenRead(taskPayload['claimToken']);
        final hasLease = currentAgent != null && currentToken != null;
        final leaseExpired = hasLease && _isClaimExpired(taskPayload, now);
        final hasAnyLeaseField = todoAgentLeaseFields.any(
          (key) => taskPayload[key] != null,
        );

        String? runToSettleId;
        Map<String, dynamic>? runToSettlePayload;
        if (hasLease && !leaseExpired) {
          if (suppliedToken != currentToken && !override) {
            throw McpToolException(
              mcpCodeClaimConflict,
              'task "${row.id}" is actively leased by $currentAgent',
              hintClaimConflict,
              details: <String, Object?>{
                'claimed_by_agent': currentAgent,
                'claimed_by_model': normalizeModelIdRead(
                  taskPayload['claimedByModel'],
                ),
                'claim_expires_at': _payloadIso(taskPayload['claimExpiresAt']),
              },
            );
          }
          final matchedRun = await _findAgentRunByToken(
            ctx,
            todoSyncId: row.id,
            claimToken: currentToken,
          );
          if (matchedRun != null) {
            final rp =
                jsonDecode(matchedRun.payloadJson) as Map<String, dynamic>;
            if (agentRunStatusFromRead(rp['status']) ==
                AgentRunStatus.running) {
              runToSettleId = matchedRun.id;
              runToSettlePayload = rp;
            }
          }
        } else if (suppliedToken != null && !override) {
          if (hasLease && leaseExpired && suppliedToken == currentToken) {
            throw McpToolException(
              mcpCodeClaimExpired,
              'lease on task "${row.id}" has expired',
              hintClaimExpired,
            );
          }
          final historicalRun = await _findAgentRunByToken(
            ctx,
            todoSyncId: row.id,
            claimToken: suppliedToken,
          );
          if (historicalRun != null) {
            final hp =
                jsonDecode(historicalRun.payloadJson) as Map<String, dynamic>;
            final hStatus = agentRunStatusFromRead(hp['status']);
            if (hStatus != null && hStatus.isTerminal) {
              throw McpToolException(
                mcpCodeClaimExpired,
                'lease token for task "${row.id}" is no longer active (${hStatus.wireName})',
                hintClaimExpired,
              );
            }
          }
          if (hasLease && suppliedToken != currentToken) {
            throw McpToolException(
              mcpCodeClaimInvalidToken,
              'claim_token does not match task "${row.id}"',
              hintClaimInvalidToken,
            );
          }
          throw McpToolException(
            mcpCodeClaimInvalidToken,
            'task "${row.id}" has no active lease matching the supplied claim_token',
            hintClaimInvalidToken,
          );
        }

        final todoFields = <String, Object?>{
          'status': 'COMPLETED',
          'percentComplete': 100,
          'completedAt': isoZ(now),
          'updatedAt': isoZ(now),
          'lastModifiedBy': 'agent',
          if (hasAnyLeaseField) ..._emptyLeaseFields(),
        };
        final result = await _writeCheckedWithNotify(
          ctx,
          notify: captureNotify,
          recordId: row.id,
          type: RecordType.todo,
          fields: todoFields,
          requestArgs: args,
        );

        Map<String, Object?>? runSummary;
        if (runToSettleId != null && runToSettlePayload != null) {
          final startedAt = _payloadInstant(runToSettlePayload['startedAt']) ?? now;
          final effectiveActual =
              actualMinutes ?? _elapsedMinutes(startedAt, now);
          final effortSnapshot =
              _positiveIntOrNull(taskPayload['effortMinutes']) ??
              _positiveIntOrNull(runToSettlePayload['effortMinutesSnapshot']);
          final effectiveNotes =
              outcomeNotes ??
              normalizeOutcomeNotesRead(runToSettlePayload['outcomeNotes']);
          await _writeInternalChecked(
            ctx,
            notify: captureNotify,
            recordId: runToSettleId,
            type: RecordType.agentRun,
            fields: <String, Object?>{
              'status': AgentRunStatus.completed.wireName,
              'endedAt': isoZ(now),
              'updatedAt': isoZ(now),
              'actualMinutes': effectiveActual,
              'effortMinutesSnapshot': effortSnapshot,
              'outcomeNotes': effectiveNotes,
            },
          );
          runSummary = <String, Object?>{
            'run_id': runToSettleId,
            'status': AgentRunStatus.completed.wireName,
            'actual_minutes': effectiveActual,
            'effort_minutes': effortSnapshot,
            'efficiency': (effortSnapshot != null &&
                    effortSnapshot > 0 &&
                    effectiveActual > 0)
                ? effortSnapshot / effectiveActual
                : null,
          };
        } else if (actualMinutes != null ||
            agentName != null ||
            modelId != null) {
          final runId = newOpId();
          final relations = await loadRelations(
            ctx.db,
            ctx.userId,
            parentType: 'todo',
            parentIds: [row.id],
          );
          final effortSnapshot = _positiveIntOrNull(taskPayload['effortMinutes']);
          final effectiveAgent = agentName ?? 'mcp-agent';
          final syntheticToken = newClaimToken();
          await _writeInternalChecked(
            ctx,
            notify: captureNotify,
            recordId: runId,
            type: RecordType.agentRun,
            fields: <String, Object?>{
              'todoSyncId': row.id,
              'todoId': null,
              'claimToken': syntheticToken,
              'agentName': effectiveAgent,
              'modelId': modelId,
              'spaceId': taskSpaceOfPayload(taskPayload),
              'tagsJson': jsonEncode(relations.tagsOf(row.id)),
              'effortMinutesSnapshot': effortSnapshot,
              'actualMinutes': actualMinutes,
              'status': AgentRunStatus.completed.wireName,
              'outcomeNotes': outcomeNotes,
              'startedAt': isoZ(now),
              'leaseExpiresAt': isoZ(now),
              'endedAt': isoZ(now),
              'updatedAt': isoZ(now),
            },
          );
          runSummary = <String, Object?>{
            'run_id': runId,
            'status': AgentRunStatus.completed.wireName,
            'actual_minutes': actualMinutes,
            'effort_minutes': effortSnapshot,
            'efficiency': (effortSnapshot != null &&
                    effortSnapshot > 0 &&
                    actualMinutes != null &&
                    actualMinutes > 0)
                ? effortSnapshot / actualMinutes
                : null,
          };
        }

        final updated = await _findRow(ctx, row.id, type: 'todo');
        return <String, Object?>{
          'task': await _taskJsonFor(ctx, updated!),
          'op': await _opJson(result),
          if (runSummary != null) 'run': runSummary,
        };
      });

      if (pendingSeq != null) {
        ctx.notifySeq(ctx.userId, pendingSeq!);
      }
      return response;
    },
  ),
  McpTool(
    name: 'reopen_task',
    description:
        'Reopen an ordinary task, or one recurring task instance identified by occurrence_id.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'task_id': _idSchema,
        'occurrence_id': {'type': 'string'},
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if task is outside the default scope'},
        'expected_rev': {'type': 'integer', 'minimum': 0},
      },
      required: ['task_id'],
    ),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['task_id']! as String,
        type: 'todo',
        spaceArg: args['space'],
      );
      _guardExpectedRev(args, row.rev);
      final now = ctx.now.toUtc();
      final taskPayload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      if (taskPayload['rrule'] != null &&
          !(taskPayload['status'] == 'COMPLETED' &&
              args['occurrence_id'] == null)) {
        final occurrenceId = _requireValidOccurrenceId(
          taskPayload,
          args['occurrence_id'],
          action: 'reopen',
        );
        final state = TaskInstanceStatePayload(
          todoSyncId: row.id,
          occurrenceId: occurrenceId,
          status: 'pending',
          completedAt: null,
          updatedAt: now,
        );
        final result = await _writeChecked(
          ctx,
          recordId: taskInstanceStateRecordId(row.id, occurrenceId),
          type: RecordType.taskInstanceState,
          fields: state.toJson(),
          requestArgs: args,
        );
        return <String, Object?>{
          'task_id': row.id,
          'occurrence_id': occurrenceId,
          'status': 'pending',
          'space': taskSpaceOfRecord(row),
          'op': await _opJson(result),
        };
      }
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.todo,
        fields: {
          'status': 'NEEDS-ACTION',
          'percentComplete': 0,
          'completedAt': null,
          'updatedAt': isoZ(now),
          'lastModifiedBy': 'agent',
        },
        requestArgs: args,
      );
      final updated = await _findRow(ctx, row.id, type: 'todo');
      return <String, Object?>{
        'task': await _taskJsonFor(ctx, updated!),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'snooze_task',
    description:
        'Defer a task to a later instant: moves due to until (ISO 8601 with timezone). '
        'Reminder rows do not sync yet, so the synced due date is the snooze surface.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'task_id': _idSchema,
        'space': {'type': 'string', 'description': 'Explicitly target a space slug if task is outside the default scope'},
        'expected_rev': {'type': 'integer', 'minimum': 0},
        'confirm': {'type': 'boolean', 'description': 'Acknowledge overwriting edits last modified by the human'},
        'until': {'type': 'string'},
      },
      required: ['task_id', 'until'],
    ),
    handler: (ctx, args) async {
      final row = await _requireVisible(
        ctx,
        id: args['task_id']! as String,
        type: 'todo',
        spaceArg: args['space'],
      );
      final currentPayload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      _guardHumanEdit(args, currentPayload, row.rev);
      final until = _parseTaskDue(args['until'], 'until');
      final now = ctx.now.toUtc();
      final fields = <String, Object?>{
        'dueDate': isoZ(until.instant),
        'dueHasTime': until.hasTime,
        'updatedAt': isoZ(now),
        'lastModifiedBy': 'agent',
      };
      _syncRecurrenceForTodoUpdate(
        currentPayload: currentPayload,
        fields: fields,
      );
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.todo,
        fields: fields,
        requestArgs: args,
      );
      final updated = await _findRow(ctx, row.id, type: 'todo');
      return <String, Object?>{
        'task': await _taskJsonFor(ctx, updated!),
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'trash_task',
    description:
        'Move a task to the recycle bin (soft delete via deletedAt — restorable in the app). '
        'Not a permanent delete. Human-created tasks and tasks outside the session space '
        'require confirm: true.',
    readOnly: false,
    destructive: true,
    inputSchema: _objectSchema({
      'task_id': _idSchema,
      'space': {'type': 'string', 'description': 'Explicitly target a space slug if task is outside the default scope'},
      'expected_rev': {'type': 'integer', 'minimum': 0},
      'confirm': {'type': 'boolean', 'description': 'Required for human-created tasks or tasks outside the session space'},
    }, required: ['task_id']),
    handler: (ctx, args) async {
      final row = await _findRow(ctx, args['task_id']! as String, type: 'todo');
      if (row == null) {
        throw McpToolException(
          mcpCodeTaskNotFound,
          'task not found: ${args['task_id']}',
          hintTaskNotFound,
        );
      }
      final registry = await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
      final scope = resolveTaskScopeWithRegistry(
        registry,
        ctx.space,
        args['space'],
        allowAll: true,
      );
      requireTaskSpaceAccess(row, scope, registry);
      if (_trashed(row)) {
        return <String, Object?>{
          'task': await _taskJsonFor(ctx, row),
          'trashed': true,
          'changed': false,
        };
      }
      _guardExpectedRev(args, row.rev);
      final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
      final taskSpace = taskSpaceOfPayload(payload);
      final createdBy = payload['createdBy'] ?? 'human';
      if ((createdBy == 'human' || taskSpace != ctx.space) &&
          args['confirm'] != true) {
        _requireConfirm(
          args,
          createdBy == 'human'
              ? 'trashing a task created by the human'
              : 'trashing a task outside the session space ($taskSpace)',
          details: {
            'task_space': taskSpace,
            'session_space': ctx.space,
            'created_by': createdBy,
            'rev': row.rev,
          },
        );
      }
      final now = ctx.now.toUtc();
      final result = await _writeChecked(
        ctx,
        recordId: row.id,
        type: RecordType.todo,
        fields: {
          'deletedAt': isoZ(now),
          'updatedAt': isoZ(now),
          'lastModifiedBy': 'agent',
        },
        requestArgs: args,
      );
      final descendantIds = await _collectLiveDescendantTodoIds(ctx, row.id);
      for (final childId in descendantIds) {
        await _writeChecked(
          ctx,
          recordId: childId,
          type: RecordType.todo,
          fields: {
            'deletedAt': isoZ(now),
            'updatedAt': isoZ(now),
            'lastModifiedBy': 'agent',
          },
          requestArgs: {'task_id': childId, 'cascade_from': row.id},
        );
      }
      final updated = await _findRow(ctx, row.id, type: 'todo');
      return <String, Object?>{
        'task': await _taskJsonFor(ctx, updated!),
        'trashed': true,
        'changed': true,
        if (descendantIds.isNotEmpty) 'trashed_subtask_ids': descendantIds,
        'op': await _opJson(result),
      };
    },
  ),
  McpTool(
    name: 'batch_create_tasks',
    description:
        'Create many tasks in one call (Todoist-style batch). Each item may carry its own '
        'idempotency_key; schema validation runs before any write. All tasks go to the '
        'session space unless space is passed explicitly. Tasks written by agents carry '
        'the reserved Agent tag and record created_by/last_modified_by = agent.',
    readOnly: false,
    destructive: false,
    inputSchema: _objectSchema(
      {
        'space': {'type': 'string', 'description': 'Target space slug for all tasks (default: session space)'},
        'tasks': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 100,
          'items': _objectSchema(
            {
              'title': {'type': 'string', 'minLength': 1},
              'due': {'type': 'string'},
              'priority': {'type': 'integer', 'minimum': 0, 'maximum': 9},
              'effort_minutes': {
                'type': ['integer', 'null'],
                'minimum': 0,
              },
              'ai_autonomy': {
                'type': ['string', 'null'],
                'description':
                    'Whether an AI agent can finish this task alone: '
                    '"$aiAutonomyAutonomous", "$aiAutonomyHumanRequired", or '
                    'null (not judged; clears ai_autonomy_reason too).',
              },
              'ai_autonomy_reason': {
                'type': ['string', 'null'],
                'maxLength': aiAutonomyReasonMaxLength,
                'description':
                    'One-line reason for the judgement (at most '
                    '$aiAutonomyReasonMaxLength characters). Forced to null '
                    'when ai_autonomy is null.',
              },
              'description': {
                'type': ['string', 'null'],
              },
              'tags': {
                'type': 'array',
                'items': {'type': 'string', 'minLength': 1},
              },
              'idempotency_key': {
                'type': 'string',
                'minLength': 1,
                'maxLength': 128,
              },
            },
            required: ['title'],
          ),
        },
      },
      required: ['tasks'],
    ),
    handler: (ctx, args) async {
      final spaceCtx = await _spaceContextFor(ctx, args, allowAll: false);
      final targetSpace = spaceCtx.scope.explicitSpace ?? ctx.space;
      final tasks = (args['tasks']! as List).cast<Map>();
      final results = <Map<String, Object?>>[];
      var created = 0;
      var failed = 0;
      for (var i = 0; i < tasks.length; i++) {
        final item = Map<String, Object?>.from(tasks[i]);
        try {
          final title = _requireTitle(item['title'], 'tasks[$i].title');
          final due = item['due'] == null
              ? null
              : parseStrictUtc(item['due'], 'tasks[$i].due');
          final aiAutonomy = _parseAiAutonomy(
            item['ai_autonomy'],
            'tasks[$i].ai_autonomy',
          );
          final aiAutonomyReason = aiAutonomy == null
              ? null
              : _parseAiAutonomyReason(
                  item['ai_autonomy_reason'],
                  'tasks[$i].ai_autonomy_reason',
                );
          final now = ctx.now.toUtc();
          final calendar = item['calendar'];
          final calendarSyncId = await resolveCalendarSyncId(
            ctx.db,
            ctx.userId,
            calendar is String ? calendar : null,
          );
          final result = await _writeChecked(
            ctx,
            recordId: newOpId(),
            type: RecordType.todo,
            fields: _taskPayloadCreate(
              title: title,
              now: now,
              due: due,
              priority: item['priority'] as int?,
              description: item['description'],
              calendarId: calendar,
              calendarSyncId: calendarSyncId,
              effortMinutes: item['effort_minutes'] as int?,
              aiAutonomy: aiAutonomy,
              aiAutonomyReason: aiAutonomyReason,
              space: targetSpace,
            ),
            requestArgs: item,
            idempotencyKey: item['idempotency_key'] as String?,
          );
          final row = await _findRow(
            ctx,
            result.serverRecord!.id,
            type: 'todo',
          );
          await replaceTags(
            ctx.db,
            ctx.userId,
            ctx.notifySeq,
            parentType: 'todo',
            parentSyncId: row!.id,
            names: item['tags'] is List
                ? (item['tags'] as List).whereType<String>()
                : const <String>[],
          );
          created++;
          results.add(<String, Object?>{
            'index': i,
            'status': result.status.name,
            'task': await _taskJsonFor(ctx, row),
          });
        } on McpToolException catch (e) {
          failed++;
          results.add(<String, Object?>{
            'index': i,
            'status': 'rejected',
            ...e.toJson(),
          });
        }
      }
      return <String, Object?>{
        'results': results,
        'created': created,
        'failed': failed,
        '_isError': failed > 0,
      };
    },
  ),
  McpTool(
    name: 'claim_next_task',
    description:
        'Return the next open (NEEDS-ACTION), non-recurring task whose '
        'ai_autonomy is "$aiAutonomyAutonomous" in the session space, ordered '
        'by priority (high to low), due (soonest first, no due last), '
        'created_at (oldest first) then record id. When agent_name is omitted '
        'or dry_run is true, stays strictly read-only (requires mcp:read) and '
        'never mutates state. When agent_name is supplied and dry_run is not '
        'true, dynamically requires mcp:write, atomically reclaims expired '
        'leases in the session space, skips actively leased tasks, locks the '
        'selected task with a random claim_token, creates a running agent_run, '
        'and returns claim.claim_token once.',
    readOnly: true,
    destructive: false,
    isReadOnlyFor: (args) => !_isLockingClaim(args),
    inputSchema: claimNextTaskInputSchema(),
    handler: (ctx, args) async {
      await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
      final now = ctx.now.toUtc();
      final agentName = _parseAgentNameOptional(args['agent_name']);
      final modelId = _parseModelIdOptional(args['model_id']);
      final leaseSeconds = _parseLeaseSeconds(args['lease_seconds']);
      final dryRun = args['dry_run'] == true;
      final locking = agentName != null && !dryRun;

      Future<Map<String, Object?>> runSelection({
        required bool mutate,
        required void Function(String userId, int seq) notify,
      }) async {
        final rows =
            await (ctx.db.select(ctx.db.records)..where(
                  (t) =>
                      t.userId.equals(ctx.userId) &
                      t.type.equals(RecordType.todo.wireName),
                ))
                .get();
        final reclaimedTaskIds = <String>[];
        final payloadsById = <String, Map<String, dynamic>>{};
        for (final row in rows) {
          payloadsById[row.id] =
              jsonDecode(row.payloadJson) as Map<String, dynamic>;
        }

        if (mutate) {
          for (final row in rows) {
            if (_trashed(row)) continue;
            final payload = payloadsById[row.id]!;
            if (taskSpaceOfPayload(payload) != ctx.space) continue;
            final claimedBy = normalizeAgentNameRead(payload['claimedByAgent']);
            if (claimedBy == null) continue;
            if (!_isClaimExpired(payload, now)) continue;

            final expiredToken = normalizeClaimTokenRead(payload['claimToken']);
            final expiredAt = _payloadInstant(payload['claimExpiresAt']) ?? now;
            await _writeInternalChecked(
              ctx,
              notify: notify,
              recordId: row.id,
              type: RecordType.todo,
              fields: <String, Object?>{
                ..._emptyLeaseFields(),
                'updatedAt': isoZ(now),
              },
            );
            if (expiredToken != null) {
              final run = await _findAgentRunByToken(
                ctx,
                todoSyncId: row.id,
                claimToken: expiredToken,
              );
              if (run != null) {
                final rp = jsonDecode(run.payloadJson) as Map<String, dynamic>;
                if (agentRunStatusFromRead(rp['status']) ==
                    AgentRunStatus.running) {
                  final startedAt = _payloadInstant(rp['startedAt']) ?? expiredAt;
                  final effectiveEnd =
                      expiredAt.isBefore(startedAt) ? now : expiredAt;
                  await _writeInternalChecked(
                    ctx,
                    notify: notify,
                    recordId: run.id,
                    type: RecordType.agentRun,
                    fields: <String, Object?>{
                      'status': AgentRunStatus.expired.wireName,
                      'endedAt': isoZ(effectiveEnd),
                      'updatedAt': isoZ(now),
                      'outcomeNotes': 'lease expired and auto-reclaimed',
                    },
                  );
                }
              }
            }
            for (final key in todoAgentLeaseFields) {
              payload[key] = null;
            }
            reclaimedTaskIds.add(row.id);
          }
        }

        final autonomous =
            <({RecordRow row, Map<String, dynamic> payload})>[];
        final humanRequired =
            <({RecordRow row, Map<String, dynamic> payload})>[];
        final leased = <Map<String, Object?>>[];
        for (final row in rows) {
          if (_trashed(row)) continue;
          final payload = payloadsById[row.id]!;
          if (taskSpaceOfPayload(payload) != ctx.space) continue;
          final status = payload['status'] ?? 'NEEDS-ACTION';
          if (status != 'NEEDS-ACTION') continue;
          final autonomy = normalizeAiAutonomyRead(payload['aiAutonomy']);
          if (autonomy == aiAutonomyHumanRequired) {
            humanRequired.add((row: row, payload: payload));
          } else if (autonomy == aiAutonomyAutonomous &&
              payload['rrule'] == null) {
            final claimedBy = normalizeAgentNameRead(payload['claimedByAgent']);
            if (claimedBy != null && !_isClaimExpired(payload, now)) {
              leased.add(<String, Object?>{
                'task_id': row.id,
                'title': payload['summary'],
                'agent_name': claimedBy,
                'model_id': normalizeModelIdRead(payload['claimedByModel']),
                'claim_expires_at': _payloadIso(payload['claimExpiresAt']),
              });
            } else {
              autonomous.add((row: row, payload: payload));
            }
          }
        }
        autonomous.sort(_compareClaimCandidates);
        humanRequired.sort(_compareClaimCandidates);
        final skipped = <Map<String, Object?>>[
          for (final candidate in humanRequired)
            <String, Object?>{
              'task_id': candidate.row.id,
              'title': candidate.payload['summary'],
              'reason': candidate.payload['aiAutonomyReason'],
            },
        ];

        if (autonomous.isEmpty) {
          return <String, Object?>{
            'task': null,
            'claim': null,
            'reclaimed_task_ids': reclaimedTaskIds,
            'leased': leased,
            'skipped': skipped,
            'recommended_model': null,
            'session_space': ctx.space,
          };
        }

        final target = autonomous.first;
        final targetRelations = await loadRelations(
          ctx.db,
          ctx.userId,
          parentType: 'todo',
          parentIds: [target.row.id],
        );
        final targetTags = targetRelations.tagsOf(target.row.id);
        final samples = await _loadAgentRunSamples(ctx);
        final recommendation = recommendAgentForTask(
          samples,
          spaceId: taskSpaceOfPayload(target.payload),
          tags: _nonAgentTags(targetTags),
          since: now.subtract(const Duration(days: 30)),
          minSamples: kDefaultEfficiencyMinSamples,
        );

        Map<String, Object?>? claimOutput;
        var resultRow = target.row;
        if (mutate) {
          final claimToken = newClaimToken();
          final runId = newOpId();
          final leaseExpiresAt = now.add(Duration(seconds: leaseSeconds));
          final targetSpace = taskSpaceOfPayload(target.payload);
          await _writeInternalChecked(
            ctx,
            notify: notify,
            recordId: target.row.id,
            type: RecordType.todo,
            fields: <String, Object?>{
              'claimedByAgent': agentName,
              'claimedByModel': modelId,
              'claimToken': claimToken,
              'claimedAt': isoZ(now),
              'claimExpiresAt': isoZ(leaseExpiresAt),
              'updatedAt': isoZ(now),
            },
          );
          await _writeInternalChecked(
            ctx,
            notify: notify,
            recordId: runId,
            type: RecordType.agentRun,
            fields: <String, Object?>{
              'todoSyncId': target.row.id,
              'todoId': null,
              'claimToken': claimToken,
              'agentName': agentName,
              'modelId': modelId,
              'spaceId': targetSpace,
              'tagsJson': jsonEncode(targetTags),
              'effortMinutesSnapshot': _positiveIntOrNull(
                target.payload['effortMinutes'],
              ),
              'actualMinutes': null,
              'status': AgentRunStatus.running.wireName,
              'outcomeNotes': null,
              'startedAt': isoZ(now),
              'leaseExpiresAt': isoZ(leaseExpiresAt),
              'endedAt': null,
              'updatedAt': isoZ(now),
            },
          );
          resultRow = (await _findRow(ctx, target.row.id, type: 'todo'))!;
          claimOutput = <String, Object?>{
            'run_id': runId,
            'claim_token': claimToken,
            'agent_name': agentName,
            'model_id': modelId,
            'claimed_at': isoZ(now),
            'claim_expires_at': isoZ(leaseExpiresAt),
            'lease_seconds': leaseSeconds,
          };
        }

        return <String, Object?>{
          'task': taskJson(resultRow, relations: targetRelations, now: now),
          'claim': claimOutput,
          'reclaimed_task_ids': reclaimedTaskIds,
          'leased': leased,
          'skipped': skipped,
          'recommended_model': recommendation?.modelId,
          if (recommendation != null)
            'recommendation': recommendation.toJson(taskId: target.row.id),
          'session_space': ctx.space,
        };
      }

      if (!locking) {
        return runSelection(mutate: false, notify: (u, s) {});
      }

      int? pendingSeq;
      void captureNotify(String u, int s) {
        if (pendingSeq == null || s > pendingSeq!) pendingSeq = s;
      }

      final response = await ctx.db.transaction(
        () => runSelection(mutate: true, notify: captureNotify),
      );
      if (pendingSeq != null) {
        ctx.notifySeq(ctx.userId, pendingSeq!);
      }
      return response;
    },
  ),
  McpTool(
    name: 'heartbeat_task_claim',
    description:
        'Extend an active lease held by the caller. Requires the exact '
        'claim_token returned once by claim_next_task; expired or mismatched '
        'leases are rejected without resurrecting them.',
    readOnly: false,
    destructive: false,
    inputSchema: heartbeatTaskClaimInputSchema(),
    handler: (ctx, args) async {
      final now = ctx.now.toUtc();
      final suppliedToken = _parseClaimTokenOptional(args['claim_token']);
      if (suppliedToken == null) {
        throw mcpValidation('claim_token must be a non-empty string');
      }
      final leaseSeconds = _parseLeaseSeconds(args['lease_seconds']);

      int? pendingSeq;
      void captureNotify(String u, int s) {
        if (pendingSeq == null || s > pendingSeq!) pendingSeq = s;
      }

      final response = await ctx.db.transaction(() async {
        final row = await _requireVisible(
          ctx,
          id: args['task_id']! as String,
          type: 'todo',
          spaceArg: args['space'],
        );
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final currentToken = normalizeClaimTokenRead(payload['claimToken']);
        if (currentToken == null || currentToken != suppliedToken) {
          final historical = await _findAgentRunByToken(
            ctx,
            todoSyncId: row.id,
            claimToken: suppliedToken,
          );
          if (historical != null) {
            final hp = jsonDecode(historical.payloadJson) as Map<String, dynamic>;
            final hStatus = agentRunStatusFromRead(hp['status']);
            if (hStatus != null && hStatus.isTerminal) {
              throw McpToolException(
                mcpCodeClaimExpired,
                'lease for task "${row.id}" has already ended (${hStatus.wireName})',
                hintClaimExpired,
              );
            }
          }
          throw McpToolException(
            mcpCodeClaimInvalidToken,
            'claim_token does not match active lease on task "${row.id}"',
            hintClaimInvalidToken,
          );
        }
        if (_isClaimExpired(payload, now)) {
          throw McpToolException(
            mcpCodeClaimExpired,
            'lease on task "${row.id}" has expired',
            hintClaimExpired,
          );
        }
        final newExpiry = now.add(Duration(seconds: leaseSeconds));
        final todoOp = await _writeInternalChecked(
          ctx,
          notify: captureNotify,
          recordId: row.id,
          type: RecordType.todo,
          fields: <String, Object?>{
            'claimExpiresAt': isoZ(newExpiry),
            'updatedAt': isoZ(now),
          },
        );
        final run = await _findAgentRunByToken(
          ctx,
          todoSyncId: row.id,
          claimToken: suppliedToken,
        );
        if (run != null) {
          final rp = jsonDecode(run.payloadJson) as Map<String, dynamic>;
          if (agentRunStatusFromRead(rp['status']) == AgentRunStatus.running) {
            await _writeInternalChecked(
              ctx,
              notify: captureNotify,
              recordId: run.id,
              type: RecordType.agentRun,
              fields: <String, Object?>{
                'leaseExpiresAt': isoZ(newExpiry),
                'updatedAt': isoZ(now),
              },
            );
          }
        }
        return <String, Object?>{
          'task_id': row.id,
          'run_id': run?.id,
          'claim_expires_at': isoZ(newExpiry),
          'lease_seconds': leaseSeconds,
          'rev': todoOp.serverRecord?.rev ?? row.rev,
        };
      });

      if (pendingSeq != null) {
        ctx.notifySeq(ctx.userId, pendingSeq!);
      }
      return response;
    },
  ),
  McpTool(
    name: 'release_task_claim',
    description:
        'Release an active lease on a task and settle its agent_run as '
        'released, failed, or blocked (or force_released when force: true and '
        'confirm: true). Keeps the task open (NEEDS-ACTION) for re-claiming.',
    readOnly: false,
    destructive: false,
    inputSchema: releaseTaskClaimInputSchema(),
    handler: (ctx, args) async {
      final now = ctx.now.toUtc();
      final force = args['force'] == true;
      final confirm = args['confirm'] == true;
      if (force && !confirm) {
        _requireConfirm(
          args,
          'forcing release of an active agent lease',
          details: <String, Object?>{
            'task_id': args['task_id'],
            'force': true,
          },
        );
      }

      final suppliedToken = _parseClaimTokenOptional(args['claim_token']);
      if (!force && suppliedToken == null) {
        throw mcpValidation(
          'claim_token is required unless force: true and confirm: true',
        );
      }

      final statusRaw = args['status'] as String?;
      final outcomeRaw = args['outcome'] as String?;
      if (statusRaw != null && outcomeRaw != null && statusRaw != outcomeRaw) {
        throw mcpValidation(
          'status ("$statusRaw") and outcome ("$outcomeRaw") must match when both are provided',
        );
      }
      final requestedStatus = force
          ? AgentRunStatus.forceReleased
          : agentRunStatusFromWire(outcomeRaw ?? statusRaw ?? 'released');

      final notesArg = _parseOutcomeNotesOptional(args['outcome_notes']);
      final reasonArg = _parseOutcomeNotesOptional(args['reason']);
      if (notesArg != null && reasonArg != null && notesArg != reasonArg) {
        throw mcpValidation(
          'outcome_notes and reason must match when both are provided',
        );
      }
      final notes = notesArg ?? reasonArg;
      final actualMinutes = _parseActualMinutesOptional(args['actual_minutes']);

      int? pendingSeq;
      void captureNotify(String u, int s) {
        if (pendingSeq == null || s > pendingSeq!) pendingSeq = s;
      }

      final response = await ctx.db.transaction(() async {
        final row = await _requireVisible(
          ctx,
          id: args['task_id']! as String,
          type: 'todo',
          spaceArg: args['space'],
        );
        final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
        final currentToken = normalizeClaimTokenRead(payload['claimToken']);
        final hasAnyLeaseField = todoAgentLeaseFields.any(
          (key) => payload[key] != null,
        );

        if (!force) {
          if (currentToken == null || currentToken != suppliedToken) {
            final historical = await _findAgentRunByToken(
              ctx,
              todoSyncId: row.id,
              claimToken: suppliedToken!,
            );
            if (historical != null) {
              final hp =
                  jsonDecode(historical.payloadJson) as Map<String, dynamic>;
              final hStatus = agentRunStatusFromRead(hp['status']);
              if (hStatus != null && hStatus.isTerminal) {
                throw McpToolException(
                  mcpCodeClaimExpired,
                  'lease for task "${row.id}" has already ended (${hStatus.wireName})',
                  hintClaimExpired,
                );
              }
            }
            throw McpToolException(
              mcpCodeClaimInvalidToken,
              'claim_token does not match active lease on task "${row.id}"',
              hintClaimInvalidToken,
            );
          }
          if (_isClaimExpired(payload, now)) {
            throw McpToolException(
              mcpCodeClaimExpired,
              'lease on task "${row.id}" has expired',
              hintClaimExpired,
            );
          }
        }

        var newRev = row.rev;
        if (hasAnyLeaseField) {
          final todoOp = await _writeInternalChecked(
            ctx,
            notify: captureNotify,
            recordId: row.id,
            type: RecordType.todo,
            fields: <String, Object?>{
              ..._emptyLeaseFields(),
              'updatedAt': isoZ(now),
            },
          );
          newRev = todoOp.serverRecord?.rev ?? row.rev;
        }

        final targetToken = currentToken ?? suppliedToken;
        RecordRow? run;
        if (targetToken != null) {
          run = await _findAgentRunByToken(
            ctx,
            todoSyncId: row.id,
            claimToken: targetToken,
          );
        }
        double? settledActual;
        String? settledRunId;
        if (run != null) {
          final rp = jsonDecode(run.payloadJson) as Map<String, dynamic>;
          if (agentRunStatusFromRead(rp['status']) == AgentRunStatus.running) {
            final startedAt = _payloadInstant(rp['startedAt']) ?? now;
            settledActual = actualMinutes ?? _elapsedMinutes(startedAt, now);
            final effortSnapshot =
                _positiveIntOrNull(payload['effortMinutes']) ??
                _positiveIntOrNull(rp['effortMinutesSnapshot']);
            await _writeInternalChecked(
              ctx,
              notify: captureNotify,
              recordId: run.id,
              type: RecordType.agentRun,
              fields: <String, Object?>{
                'status': requestedStatus.wireName,
                'endedAt': isoZ(now),
                'updatedAt': isoZ(now),
                'actualMinutes': settledActual,
                'effortMinutesSnapshot': effortSnapshot,
                'outcomeNotes':
                    notes ?? normalizeOutcomeNotesRead(rp['outcomeNotes']),
              },
            );
            settledRunId = run.id;
          }
        }

        return <String, Object?>{
          'task_id': row.id,
          'run_id': settledRunId,
          'status': requestedStatus.wireName,
          'actual_minutes': settledActual,
          'ended_at': isoZ(now),
          'rev': newRev,
        };
      });

      if (pendingSeq != null) {
        ctx.notifySeq(ctx.userId, pendingSeq!);
      }
      return response;
    },
  ),
  McpTool(
    name: 'get_agent_efficiency',
    description:
        'Read-only. Aggregate finished agent_run history by (agent_name, '
        'model_id) using weighted efficiency (Σeffort / Σactual), success rate, '
        'completion rate, and confidence tier. When task_id is provided, also '
        'returns a tiered recommendation (space+tag → space → global) or '
        'recommended: null when samples are below min_samples.',
    readOnly: true,
    destructive: false,
    inputSchema: getAgentEfficiencyInputSchema(),
    handler: (ctx, args) async {
      final now = ctx.now.toUtc();
      final rawSpace = args['space'] as String?;
      final String spaceFilter;
      if (rawSpace == 'all') {
        await validateSessionSpace(ctx.db, ctx.userId, ctx.space);
        spaceFilter = 'all';
      } else {
        final spaceCtx = await _spaceContextFor(ctx, args, allowAll: false);
        spaceFilter = spaceCtx.scope.explicitSpace ?? ctx.space;
      }

      final rawTag = args['tag'] as String?;
      final tagFilter =
          (rawTag == null || rawTag.trim().isEmpty) ? null : rawTag.trim();
      final agentFilter = _parseAgentNameOptional(args['agent_name']);
      final modelFilter = _parseModelIdOptional(args['model_id']);
      final since = args['since'] == null
          ? now.subtract(const Duration(days: 30))
          : parseStrictUtc(args['since'], 'since');
      final until = args['until'] == null
          ? null
          : parseStrictUtc(args['until'], 'until');
      if (until != null && until.isBefore(since)) {
        throw mcpValidation('until must not be before since');
      }
      final minSamples =
          args['min_samples'] as int? ?? kDefaultEfficiencyMinSamples;

      final samples = await _loadAgentRunSamples(ctx);
      final groups = computeAgentEfficiency(
        samples,
        spaceId: spaceFilter,
        tag: tagFilter,
        agentName: agentFilter,
        modelId: modelFilter,
        since: since,
        until: until,
        minSamples: minSamples,
      );

      Map<String, Object?>? recommendationOutput;
      final taskId = args['task_id'] as String?;
      if (taskId != null) {
        final taskRow = await _requireVisible(
          ctx,
          id: taskId,
          type: 'todo',
          spaceArg: rawSpace == 'all' ? 'all' : args['space'],
        );
        final relations = await loadRelations(
          ctx.db,
          ctx.userId,
          parentType: 'todo',
          parentIds: [taskRow.id],
        );
        final rec = recommendAgentForTask(
          samples,
          spaceId: taskSpaceOfRecord(taskRow),
          tags: _nonAgentTags(relations.tagsOf(taskRow.id)),
          since: since,
          until: until,
          minSamples: minSamples,
        );
        recommendationOutput = rec != null
            ? rec.toJson(taskId: taskRow.id)
            : <String, Object?>{
                'task_id': taskRow.id,
                'recommended': null,
                'reason': 'insufficient_samples',
              };
      }

      return <String, Object?>{
        'window': <String, Object?>{
          'since': isoZ(since),
          'until': until == null ? null : isoZ(until),
        },
        'scope': <String, Object?>{
          'space': spaceFilter,
          'tag': tagFilter,
          if (agentFilter != null) 'agent_name': agentFilter,
          if (modelFilter != null) 'model_id': modelFilter,
        },
        'min_samples': minSamples,
        'groups': [for (final g in groups) g.toJson()],
        if (recommendationOutput != null)
          'recommendation': recommendationOutput,
      };
    },
  ),
];

final Random _claimTokenRandom = Random.secure();

String newClaimToken() {
  final bytes = List<int>.generate(16, (_) => _claimTokenRandom.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // UUID v4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  final hex = [
    for (final b in bytes) b.toRadixString(16).padLeft(2, '0'),
  ].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20, 32)}';
}

bool _isLockingClaim(Map<String, Object?> args) {
  if (args['dry_run'] == true) return false;
  final agentName = args['agent_name'];
  return agentName is String && agentName.trim().isNotEmpty;
}

bool _isClaimExpired(Map<String, dynamic> payload, DateTime now) {
  final expires = _payloadInstant(payload['claimExpiresAt']);
  if (expires == null) return true;
  return !expires.toUtc().isAfter(now.toUtc());
}

Map<String, Object?> _emptyLeaseFields() => const <String, Object?>{
  'claimedByAgent': null,
  'claimedByModel': null,
  'claimToken': null,
  'claimedAt': null,
  'claimExpiresAt': null,
};

int? _positiveIntOrNull(Object? raw) =>
    raw is int && raw > 0 ? raw : null;

double _elapsedMinutes(DateTime startedAt, DateTime endedAt) {
  final ms = endedAt.toUtc().difference(startedAt.toUtc()).inMilliseconds;
  final minutes = ms / 60000.0;
  return minutes < 0.1 ? 0.1 : minutes;
}

String? _parseAgentNameOptional(Object? raw) {
  try {
    return normalizeAgentNameWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

String? _parseModelIdOptional(Object? raw) {
  try {
    return normalizeModelIdWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

String? _parseClaimTokenOptional(Object? raw) {
  try {
    return normalizeClaimTokenWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

String? _parseOutcomeNotesOptional(Object? raw) {
  try {
    return normalizeOutcomeNotesWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

double? _parseActualMinutesOptional(Object? raw) {
  try {
    return normalizeActualMinutesWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

int _parseLeaseSeconds(Object? raw) {
  try {
    return normalizeLeaseSecondsWire(raw);
  } on FormatException catch (e) {
    throw mcpValidation(e.message);
  }
}

List<String> _nonAgentTags(Iterable<String> tags) => [
  for (final tag in tags)
    if (!isAgentTagName(tag)) tag,
];

Future<OpResult> _writeInternalChecked(
  McpToolContext ctx, {
  required void Function(String userId, int seq) notify,
  required String recordId,
  required RecordType type,
  required Map<String, Object?> fields,
}) async {
  final result = await applyInternalOp(
    db: ctx.db,
    userId: ctx.userId,
    op: PushOp(
      opId: newOpId(),
      op: OpType.upsert,
      recordId: recordId,
      type: type,
      fields: fields,
    ),
    notify: notify,
  );
  if (result.status == OpStatus.conflict) {
    throw McpToolException(
      mcpCodeWriteConflict,
      'write conflicted with a newer tombstone (code: ${result.code})',
      defaultHint(mcpCodeWriteConflict),
    );
  }
  if (result.status != OpStatus.applied) {
    throw McpToolException(
      mcpCodeWriteRejected,
      'write rejected by the sync layer (code: ${result.code})',
      'Retry with a complete, valid record body.',
    );
  }
  return result;
}

Future<OpResult> _writeCheckedWithNotify(
  McpToolContext ctx, {
  required void Function(String userId, int seq) notify,
  required String recordId,
  required RecordType type,
  required Map<String, Object?> fields,
  required Map<String, Object?> requestArgs,
  String? idempotencyKey,
}) async {
  final opId = idempotencyKey ?? newOpId();
  final result = await applyInternalOp(
    db: ctx.db,
    userId: ctx.userId,
    op: PushOp(
      opId: opId,
      op: OpType.upsert,
      recordId: recordId,
      type: type,
      fields: fields,
    ),
    notify: notify,
  );
  if (idempotencyKey != null) {
    ctx.idempotency.record(ctx.userId, opId, stableJson(requestArgs));
  }
  if (result.status == OpStatus.conflict) {
    throw McpToolException(
      mcpCodeWriteConflict,
      'write conflicted with a newer tombstone (code: ${result.code})',
      defaultHint(mcpCodeWriteConflict),
    );
  }
  if (result.status != OpStatus.applied) {
    throw McpToolException(
      mcpCodeWriteRejected,
      'write rejected by the sync layer (code: ${result.code})',
      'Retry with a complete, valid record body; check for a type mismatch '
          'on an existing record id.',
    );
  }
  return result;
}

Future<RecordRow?> _findAgentRunByToken(
  McpToolContext ctx, {
  required String todoSyncId,
  required String claimToken,
}) async {
  final rows =
      await (ctx.db.select(ctx.db.records)..where(
            (t) =>
                t.userId.equals(ctx.userId) &
                t.type.equals(RecordType.agentRun.wireName) &
                t.deleted.equals(false),
          ))
          .get();
  RecordRow? match;
  for (final row in rows) {
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    if (payload['todoSyncId'] != todoSyncId) continue;
    if (payload['claimToken'] != claimToken) continue;
    if (match == null || row.rev > match.rev) {
      match = row;
    }
  }
  return match;
}

Future<List<AgentRunSample>> _loadAgentRunSamples(McpToolContext ctx) async {
  final rows =
      await (ctx.db.select(ctx.db.records)..where(
            (t) =>
                t.userId.equals(ctx.userId) &
                t.type.equals(RecordType.agentRun.wireName) &
                t.deleted.equals(false),
          ))
          .get();
  final samples = <AgentRunSample>[];
  for (final row in rows) {
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    final status = agentRunStatusFromRead(payload['status']);
    final agentName = normalizeAgentNameRead(payload['agentName']);
    if (status == null || agentName == null) continue;
    final tagsRaw = payload['tagsJson'];
    var tags = const <String>[];
    if (tagsRaw is String && tagsRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(tagsRaw);
        if (decoded is List) {
          tags = [
            for (final item in decoded)
              if (item is String && item.trim().isNotEmpty) item.trim(),
          ];
        }
      } on FormatException {
        tags = const <String>[];
      }
    }
    final rawSpace = payload['spaceId'];
    final spaceId = rawSpace is String && rawSpace.trim().isNotEmpty
        ? rawSpace.trim()
        : personalSpaceSlug;
    samples.add(
      AgentRunSample(
        agentName: agentName,
        modelId: normalizeModelIdRead(payload['modelId']),
        spaceId: spaceId,
        tags: tags,
        status: status,
        effortMinutes: _positiveIntOrNull(payload['effortMinutesSnapshot']),
        actualMinutes: normalizeActualMinutesRead(payload['actualMinutes']),
        startedAt: _payloadInstant(payload['startedAt']),
        endedAt: _payloadInstant(payload['endedAt']),
      ),
    );
  }
  return samples;
}

// R9.1 §53 claim_next_task order: priority high→low (missing = 0), due
// soonest→none, created oldest→newest, then record id. Null due/created sort
// last so undated tasks never jump ahead of dated ones.
int _compareClaimCandidates(
  ({RecordRow row, Map<String, dynamic> payload}) a,
  ({RecordRow row, Map<String, dynamic> payload}) b,
) {
  final priorityA = a.payload['priority'] is num
      ? (a.payload['priority'] as num).toInt()
      : 0;
  final priorityB = b.payload['priority'] is num
      ? (b.payload['priority'] as num).toInt()
      : 0;
  if (priorityA != priorityB) return priorityB.compareTo(priorityA);
  final dueA = _payloadInstant(a.payload['dueDate']);
  final dueB = _payloadInstant(b.payload['dueDate']);
  if (dueA != null && dueB != null) {
    final compared = dueA.compareTo(dueB);
    if (compared != 0) return compared;
  } else if (dueA != null) {
    return -1;
  } else if (dueB != null) {
    return 1;
  }
  final createdA = _payloadInstant(a.payload['createdAt']);
  final createdB = _payloadInstant(b.payload['createdAt']);
  if (createdA != null && createdB != null) {
    final compared = createdA.compareTo(createdB);
    if (compared != 0) return compared;
  } else if (createdA != null) {
    return -1;
  } else if (createdB != null) {
    return 1;
  }
  return a.row.id.compareTo(b.row.id);
}

void _fillSlots(
  List<Map<String, Object?>> slots,
  DateTime gapStart,
  DateTime gapEnd,
  Duration duration,
) {
  if (slots.length >= 10) {
    return;
  }
  if (gapEnd.difference(gapStart) >= duration) {
    slots.add(<String, Object?>{
      'start': isoZ(gapStart),
      'end': isoZ(gapStart.add(duration)),
    });
  }
}
