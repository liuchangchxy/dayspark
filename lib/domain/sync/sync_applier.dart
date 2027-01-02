import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/agent_run_writer.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/records/writers/task_allocation_writer.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/utils/due_semantics.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import 'sync_fold.dart';
import 'sync_payload.dart';

/// A remote record that matched a different local row by `icsUid` (S-10).
///
/// [duplicate] describes the local row that was folded into the canonical
/// record: its sync identity and snapshots are obsolete after the apply.
class AppliedRemote {
  const AppliedRemote({this.duplicate});

  final DuplicateFold? duplicate;
}

/// Outcome of applying one server record.
///
/// Protocol: applies unconditionally — push rounds run before pull, so
/// pending local ops were already resolved against the server; pull never
/// consults the outbox (records whose push result was `conflict` were
/// overwritten here and dropped from the outbox during the push step).
///
/// Every row write goes through `writers/` with the caller's [RecordScope]
/// — the applier materialises remote truth, so it registers the derived
/// state change but never enqueues an outbox op (that would echo the
/// server's own value back as a local push).
class SyncApplier {
  SyncApplier(this.db);

  final AppDatabase db;

  /// Tag associations that arrived before the tag or parent row they point
  /// at. Pull is watermark-based, so an association skipped now would never
  /// be delivered again; parking it per database lets a later apply (even
  /// from a fresh [SyncApplier] instance) re-link it once dependencies land.
  static final Expando<Map<String, SyncRecord>> _pendingTagAssociations =
      Expando<Map<String, SyncRecord>>('SyncApplier.pendingTagAssociations');

  /// Child todos that arrived before the parent todo named by their
  /// `parentSyncId`. Because `todos` has no `parentSyncId` column, parking
  /// `childSyncId -> parentSyncId` per database lets a later parent apply
  /// restore the link even from a fresh [SyncApplier] instance.
  static final Expando<Map<String, String>> _pendingTodoParents =
      Expando<Map<String, String>>('SyncApplier.pendingTodoParents');

  Map<String, SyncRecord> _pendingAssociations() =>
      _pendingTagAssociations[db] ??= <String, SyncRecord>{};

  Map<String, String> _pendingTodoParentMap() =>
      _pendingTodoParents[db] ??= <String, String>{};

  /// Returns false when the record is malformed or is a tombstone with no
  /// local row (nothing to soft-delete); such records are skipped instead
  /// of failing the whole round.
  Future<bool> apply(SyncRecord record, RecordScope tx) async {
    return (await applyDetailed(record, tx)) != null;
  }

  /// Applies [record] and reports the duplicate fold when the record matched
  /// a local row through `icsUid` instead of `syncId` (S-10). Returns null
  /// when the record was skipped.
  Future<AppliedRemote?> applyDetailed(
    SyncRecord record,
    RecordScope tx,
  ) async {
    try {
      final result = switch (record.type) {
        RecordType.event => await _applyEvent(record, tx),
        RecordType.todo => await _applyTodo(record, tx),
        RecordType.taskAllocation => await _applyTaskAllocation(record, tx),
        RecordType.taskInstanceState => await _applyTaskInstanceState(
          record,
          tx,
        ),
        RecordType.reminder => await _applyReminder(record, tx),
        RecordType.tag => await _applyTag(record, tx),
        RecordType.tagAssociation => await _applyTagAssociation(record, tx),
        RecordType.attachment => await _applyAttachment(record, tx),
        RecordType.calendar => await _applyCalendar(record, tx),
        RecordType.space => await _applySpace(record, tx),
        RecordType.agentRun => await _applyAgentRun(record, tx),
      };
      // A dependency-bearing record may be exactly what a parked tag
      // association was waiting for; retry those now that it has landed.
      if (record.type != RecordType.tagAssociation) {
        await _flushPendingTagAssociations();
      }
      return result;
    } on FormatException catch (e) {
      debugPrint('sync applier: skip ${record.id}: $e');
      return null;
    }
  }

  Future<AppliedRemote?> _applySpace(SyncRecord record, RecordScope tx) async {
    final existing = await (db.select(
      db.spaces,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();
    if (record.deleted) {
      if (existing == null || isBuiltInSpaceSlug(existing.slug)) return null;
      await (db.delete(db.spaces)..where((t) => t.id.equals(existing.id))).go();
      return const AppliedRemote();
    }
    final payload = record.payload;
    final slug = normalizeSpaceSlug(requireString(payload, 'slug'));
    if (slug == null || isBuiltInSpaceSlug(slug)) return null;
    final bySlug = await (db.select(
      db.spaces,
    )..where((t) => t.slug.equals(slug))).getSingleOrNull();
    final target = existing ?? bySlug;
    final companion = SpacesCompanion(
      slug: Value(slug),
      name: Value(optionalString(payload['name']) ?? slug),
      description: Value(optionalString(payload['description'])),
      kind: const Value(spaceKindProject),
      color: Value(optionalString(payload['color']) ?? '#5F7183'),
      sortOrder: Value(optionalInt(payload['sortOrder']) ?? 2),
      updatedAt: Value(parseIso(payload['updatedAt']) ?? record.serverTs),
      deletedAt: Value(parseIso(payload['deletedAt'])),
      syncId: Value(record.id),
      serverRev: Value(record.rev),
    );
    if (target == null) {
      await db.into(db.spaces).insert(
        companion.copyWith(
          createdAt: Value(parseIso(payload['createdAt']) ?? DateTime.now()),
        ),
      );
    } else {
      await (db.update(
        db.spaces,
      )..where((t) => t.id.equals(target.id))).write(companion);
    }
    return const AppliedRemote();
  }

  /// §23: calendars are an entity. Applying one creates the same calendar on
  /// this device — name, colour, time zone and the Default flag — instead of
  /// leaving a placeholder row that the first arriving event silently adopts.
  Future<AppliedRemote?> _applyCalendar(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.calendars,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      if (existing == null) return null;
      await _dropCalendar(existing.id);
      return const AppliedRemote();
    }

    final payload = record.payload;
    final name = requireString(payload, 'name');
    final isDefault = optionalBool(payload['isDefault']) ?? false;

    // A device that created this calendar before calendars synced has a row
    // with no identity. Adopting it (same name, still unlinked) keeps its
    // events instead of forking a second calendar with the same name.
    final target =
        existing ??
        await (db.select(db.calendars)
              ..where((t) => t.name.equals(name) & t.syncId.isNull()))
            .getSingleOrNull();

    if (isDefault && (target == null || !target.isDefault)) {
      // Exactly one Default Calendar: moving the flag is one decision, so it
      // cannot leave two defaults behind on a device that already had one.
      await (db.update(db.calendars)..where((t) => t.isDefault.equals(true)))
          .write(const CalendarsCompanion(isDefault: Value(false)));
    }

    final companion = CalendarsCompanion(
      name: Value(name),
      color: Value(optionalString(payload['color']) ?? '#2563EB'),
      timezone: Value(optionalString(payload['timezone']) ?? 'UTC'),
      isDefault: Value(isDefault),
      isActive: Value(optionalBool(payload['isActive']) ?? true),
      sortOrder: Value(optionalInt(payload['sortOrder']) ?? 0),
      syncId: Value(record.id),
      serverRev: Value(record.rev),
    );

    if (target == null) {
      await db.into(db.calendars).insert(companion);
    } else {
      await (db.update(
        db.calendars,
      )..where((t) => t.id.equals(target.id))).write(companion);
    }
    await _repairDefaultCalendar();
    return const AppliedRemote();
  }

  /// Removes a calendar that another device deleted. Any row still pointing at
  /// it moves to the Default Calendar first: the origin re-homed its own
  /// contents, and a straggler here must not be deleted by a foreign-key
  /// cascade just because its move has not arrived yet.
  Future<void> _dropCalendar(int id) async {
    final fallback =
        await (db.select(db.calendars)
              ..where((t) => t.id.equals(id).not() & t.isDefault.equals(true))
              ..limit(1))
            .getSingleOrNull();
    final target =
        fallback ??
        await (db.select(db.calendars)
              ..where((t) => t.id.equals(id).not())
              ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)])
              ..limit(1))
            .getSingleOrNull();
    if (target != null) {
      await (db.update(db.events)..where((t) => t.calendarId.equals(id))).write(
        EventsCompanion(calendarId: Value(target.id)),
      );
      await (db.update(db.todos)..where((t) => t.calendarId.equals(id))).write(
        TodosCompanion(calendarId: Value(target.id)),
      );
    } else {
      // Last calendar on the device: nothing to re-home onto. Keep the row
      // rather than cascade its contents away; the next pull will bring the
      // replacement calendar.
      return;
    }
    await (db.delete(db.calendars)..where((t) => t.id.equals(id))).go();
    await _repairDefaultCalendar();
  }

  /// The product assumes one Default Calendar exists at all times. A remote
  /// delete or a remote promotion can leave zero; pick the lowest sort order
  /// so "where does a new object go?" always has an answer.
  Future<void> _repairDefaultCalendar() async {
    final rows = await (db.select(db.calendars)).get();
    if (rows.isEmpty || rows.any((row) => row.isDefault)) return;
    rows.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    await (db.update(db.calendars)..where((t) => t.id.equals(rows.first.id)))
        .write(const CalendarsCompanion(isDefault: Value(true)));
  }

  Future<AppliedRemote?> _applyEvent(SyncRecord record, RecordScope tx) async {
    final payload = record.payload;
    var existing = await (db.select(
      db.events,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      if (existing == null) return null;
      if (existing.deletedAt != null) {
        await EventWriter.applyRemoteRev(
          db,
          tx,
          existing.id,
          record.rev,
          tombstoneAt: record.serverTs,
        );
      } else {
        // Local trash mirrors the server tombstone; the row itself stays
        // so the recycle-bin restore path keeps working.
        await EventWriter.applyRemoteTombstone(
          db,
          tx,
          existing.id,
          serverTs: record.serverTs,
          rev: record.rev,
        );
      }
      return const AppliedRemote();
    }

    // S-10: a guest-imported row carries the same `icsUid` as a record that
    // already lives on the server under another syncId. Adopt the local row
    // as the canonical record instead of inserting a second copy; the fold
    // completion then moves its children onto the canonical identity.
    DuplicateFold? fold;
    if (existing == null) {
      final uid = optionalString(payload['icsUid']);
      if (uid != null && uid.isNotEmpty) {
        final duplicate = await (db.select(db.events)
              ..where((t) => t.icsUid.equals(uid) & t.deletedAt.isNull())
              ..orderBy([(t) => OrderingTerm.asc(t.id)])
              ..limit(1))
            .getSingleOrNull();
        if (duplicate != null && duplicate.syncId != record.id) {
          fold = await prepareDuplicateFoldByLocalId(
            db,
            type: RecordType.event,
            duplicateLocalId: duplicate.id,
            canonicalSyncId: record.id,
          );
          existing = await (db.select(
            db.events,
          )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();
        }
      }
    }

    final isAllDay = optionalBool(payload['isAllDay']) ?? false;
    final rawStart = requireDateTime(payload, 'startDt');
    final rawEnd = requireDateTime(payload, 'endDt');
    final companion = EventsCompanion(
      calendarId: Value(
        await resolveCalendarId(
          db,
          payload['calendarId'],
          calendarSyncId: optionalString(payload['calendarSyncId']),
        ),
      ),
      summary: Value(requireString(payload, 'summary')),
      startDt: Value(isAllDay ? civilDateFromInstant(rawStart)! : rawStart),
      endDt: Value(isAllDay ? civilDateFromInstant(rawEnd)! : rawEnd),
      isAllDay: Value(isAllDay),
      description: Value(optionalString(payload['description'])),
      location: Value(optionalString(payload['location'])),
      rrule: Value(optionalString(payload['rrule'])),
      exdates: Value(optionalString(payload['exdates'])),
      deletedAt: Value(parseIso(payload['deletedAt'])),
      createdAt: Value(parseIso(payload['createdAt']) ?? DateTime.now()),
      updatedAt: Value(parseIso(payload['updatedAt']) ?? record.serverTs),
      // Absent on payloads from older clients: keep whatever the row has.
      icsUid: payload.containsKey('icsUid')
          ? Value(optionalString(payload['icsUid']))
          : Value(existing?.icsUid),
      syncId: Value(record.id),
      serverRev: Value(record.rev),
    );
    await EventWriter.applyRemote(
      db,
      tx,
      existingId: existing?.id,
      data: companion,
      previousReference: existing?.startDt,
    );
    await _relinkReminders('event', record.id);
    await _relinkAttachments('event', record.id);
    return AppliedRemote(duplicate: fold);
  }

  Future<AppliedRemote?> _applyTodo(SyncRecord record, RecordScope tx) async {
    final payload = record.payload;
    var existing = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      _pendingTodoParentMap().remove(record.id);
      if (payload['hardDelete'] == true) {
        final applied = await TodoWriter.applyRemoteHardDelete(
          db,
          tx,
          syncId: record.id,
          localId: existing?.id,
        );
        return applied ? const AppliedRemote() : null;
      }
      if (existing == null) return null;
      if (existing.deletedAt != null) {
        await TodoWriter.applyRemoteRev(
          db,
          tx,
          existing.id,
          record.rev,
          tombstoneAt: record.serverTs,
        );
      } else {
        await TodoWriter.applyRemoteTombstone(
          db,
          tx,
          existing.id,
          serverTs: record.serverTs,
          rev: record.rev,
        );
      }
      return const AppliedRemote();
    }

    // S-10: see _applyEvent.
    DuplicateFold? fold;
    if (existing == null) {
      final uid = optionalString(payload['icsUid']);
      if (uid != null && uid.isNotEmpty) {
        final duplicate = await (db.select(db.todos)
              ..where((t) => t.icsUid.equals(uid) & t.deletedAt.isNull())
              ..orderBy([(t) => OrderingTerm.asc(t.id)])
              ..limit(1))
            .getSingleOrNull();
        if (duplicate != null && duplicate.syncId != record.id) {
          fold = await prepareDuplicateFoldByLocalId(
            db,
            type: RecordType.todo,
            duplicateLocalId: duplicate.id,
            canonicalSyncId: record.id,
          );
          existing = await (db.select(
            db.todos,
          )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();
        }
      }
    }

    final spaceId = _normalizedTodoSpace(
      optionalString(payload['spaceId']) ??
          existing?.spaceId ??
          personalSpaceSlug,
    );
    var parentId = existing?.parentId;
    if (existing != null && parentId == existing.id) {
      parentId = null;
    }
    if (payload.containsKey('parentSyncId')) {
      final raw = payload['parentSyncId'];
      if (raw == null) {
        // Explicit null detaches the child on this device too. Leaving the
        // old local link in place made the two devices' trees diverge
        // permanently because the next remote payload keeps the null.
        parentId = null;
        _pendingTodoParentMap().remove(record.id);
      } else if (raw is String) {
        if (raw.isEmpty) {
          parentId = null;
          _pendingTodoParentMap().remove(record.id);
        } else if (raw == record.id) {
          debugPrint('sync applier: ignore self-loop parent link ${record.id}');
          _pendingTodoParentMap().remove(record.id);
        } else {
          final parent = await (db.select(
            db.todos,
          )..where((t) => t.syncId.equals(raw))).getSingleOrNull();
          // Parent not on this device yet → park the mapping and keep the
          // child top-level (or preserve an existing local link from an S-10
          // duplicate fold) until the parent lands.
          if (parent != null) {
            _pendingTodoParentMap().remove(record.id);
            if (_normalizedTodoSpace(parent.spaceId) != spaceId) {
              debugPrint(
                'sync applier: ignore cross-space parent link '
                '${record.id} ($spaceId) -> $raw (${parent.spaceId})',
              );
            } else if (await _wouldCreateTodoCycle(existing?.id, parent.id)) {
              debugPrint(
                'sync applier: ignore cyclic parent link ${record.id} -> $raw',
              );
            } else {
              parentId = parent.id;
            }
          } else {
            _pendingTodoParentMap()[record.id] = raw;
            if (existing == null) {
              parentId = null;
            }
          }
        }
      }
    }

    // A payload carrying only the rrule projection (no recurrence group) is
    // classified unknownLegacy — the same rule ICS import uses: recurrence
    // that cannot be resolved is flagged for confirmation, never guessed.
    final recurrence =
        payload.containsKey('recurrenceSpec') ||
            payload.containsKey('recurrenceRevision') ||
            payload.containsKey('recurrenceLegacyState')
        ? TodoRecurrence.fromWire(payload)
        : (optionalString(payload['rrule']) == null
              ? TodoRecurrence.none()
              : TodoRecurrence.unknownLegacy());
    // R9.1 §53: absent keys (older server / snapshot) keep the local
    // judgement; present keys win by field-level LWW. A judgement that reads
    // as null (not judged) forces the reason to null, and a malformed or
    // overlong reason reads as no reason instead of failing the pull.
    final aiAutonomy = payload.containsKey('aiAutonomy')
        ? normalizeAiAutonomyRead(payload['aiAutonomy'])
        : normalizeAiAutonomyRead(existing?.aiAutonomy);
    final aiAutonomyReason = aiAutonomy == null
        ? null
        : payload.containsKey('aiAutonomyReason')
        ? normalizeAiAutonomyReasonRead(payload['aiAutonomyReason'])
        : normalizeAiAutonomyReasonRead(existing?.aiAutonomyReason);
    // Agent polling lease hot fields: absent keys keep local values (older
    // server or partial field-level LWW update); present keys win.
    final claimedByAgent = payload.containsKey('claimedByAgent')
        ? normalizeAgentNameRead(payload['claimedByAgent'])
        : normalizeAgentNameRead(existing?.claimedByAgent);
    final claimedByModel = payload.containsKey('claimedByModel')
        ? normalizeModelIdRead(payload['claimedByModel'])
        : normalizeModelIdRead(existing?.claimedByModel);
    final claimToken = payload.containsKey('claimToken')
        ? normalizeClaimTokenRead(payload['claimToken'])
        : normalizeClaimTokenRead(existing?.claimToken);
    final claimedAt = payload.containsKey('claimedAt')
        ? parseIso(payload['claimedAt'])
        : existing?.claimedAt;
    final claimExpiresAt = payload.containsKey('claimExpiresAt')
        ? parseIso(payload['claimExpiresAt'])
        : existing?.claimExpiresAt;
    final rawDue = parseIso(payload['dueDate']);
    final dueHasTime = optionalBool(payload['dueHasTime']);
    final dueDate = resolveDueFromWire(rawDue, explicit: dueHasTime);
    final companion = TodosCompanion(
      calendarId: Value(
        await resolveCalendarId(
          db,
          payload['calendarId'],
          calendarSyncId: optionalString(payload['calendarSyncId']),
        ),
      ),
      summary: Value(requireString(payload, 'summary')),
      dueDate: Value(dueDate),
      // Absent on payloads written before this column existed: null means
      // unknown, and the readers fall back to the legacy midnight rule.
      dueHasTime: Value(dueHasTime),
      startDate: Value(parseIso(payload['startDate'])),
      priority: Value(optionalInt(payload['priority']) ?? 0),
      status: Value(optionalString(payload['status']) ?? 'NEEDS-ACTION'),
      description: Value(optionalString(payload['description'])),
      rrule: Value(optionalString(payload['rrule'])),
      completedAt: Value(parseIso(payload['completedAt'])),
      completionReversibleUntil: Value(
        parseIso(payload['completionReversibleUntil']),
      ),
      percentComplete: Value(optionalInt(payload['percentComplete']) ?? 0),
      effortMinutes: Value(
        normalizeEffortMinutes(optionalInt(payload['effortMinutes'])),
      ),
      deletedAt: Value(parseIso(payload['deletedAt'])),
      createdAt: Value(parseIso(payload['createdAt']) ?? DateTime.now()),
      updatedAt: Value(parseIso(payload['updatedAt']) ?? record.serverTs),
      sortOrder: Value(optionalInt(payload['sortOrder']) ?? 0),
      parentId: Value(parentId),
      spaceId: Value(spaceId),
      createdBy: Value(
        optionalString(payload['createdBy']) ??
            existing?.createdBy ??
            'human',
      ),
      lastModifiedBy: Value(
        optionalString(payload['lastModifiedBy']) ??
            existing?.lastModifiedBy ??
            'human',
      ),
      // Absent on payloads from older clients: keep whatever the row has.
      icsUid: payload.containsKey('icsUid')
          ? Value(optionalString(payload['icsUid']))
          : Value(existing?.icsUid),
      aiAutonomy: Value(aiAutonomy),
      aiAutonomyReason: Value(aiAutonomyReason),
      claimedByAgent: Value(claimedByAgent),
      claimedByModel: Value(claimedByModel),
      claimToken: Value(claimToken),
      claimedAt: Value(claimedAt),
      claimExpiresAt: Value(claimExpiresAt),
      syncId: Value(record.id),
      serverRev: Value(record.rev),
    );
    if (recurrence.spec != null &&
        optionalString(payload['rrule']) != recurrence.spec!.rule.canonical) {
      throw const FormatException('legacy recurrence projection mismatch');
    }
    await TodoWriter.applyRemote(
      db,
      tx,
      existingId: existing?.id,
      data: companion,
      recurrence: recurrence,
      previousReference: existing?.dueDate,
    );
    final appliedTodo = await (db.select(
      db.todos,
    )..where((row) => row.syncId.equals(record.id))).getSingleOrNull();
    await (db.update(db.taskInstanceStates)
          ..where((row) => row.todoSyncId.equals(record.id)))
        .write(TaskInstanceStatesCompanion(todoId: Value(appliedTodo?.id)));
    await (db.update(db.agentRuns)
          ..where((row) => row.todoSyncId.equals(record.id)))
        .write(AgentRunsCompanion(todoId: Value(appliedTodo?.id)));
    if (appliedTodo != null) {
      await _relinkChildTodos(
        record.id,
        appliedTodo.id,
        parentSpaceId: _normalizedTodoSpace(appliedTodo.spaceId),
      );
    }
    await _relinkReminders('todo', record.id);
    await _relinkAttachments('todo', record.id);
    return AppliedRemote(duplicate: fold);
  }

  Future<AppliedRemote?> _applyAgentRun(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.agentRuns,
    )..where((row) => row.syncId.equals(record.id))).getSingleOrNull();
    if (record.deleted) {
      if (existing == null) return null;
      await AgentRunWriter.applyRemoteDelete(db, tx, existing.id);
      return const AppliedRemote();
    }
    final payload = record.payload;
    final todoSyncId = requireString(payload, 'todoSyncId').trim();
    final claimToken = normalizeClaimTokenWire(payload['claimToken']);
    final agentName = normalizeAgentNameWire(payload['agentName']);
    if (todoSyncId.isEmpty || claimToken == null || agentName == null) {
      throw const FormatException('invalid agent_run identity fields');
    }
    final status = agentRunStatusFromWire(payload['status']);
    final startedAt = requireDateTime(payload, 'startedAt');
    final leaseExpiresAt = requireDateTime(payload, 'leaseExpiresAt');
    final updatedAt = parseIso(payload['updatedAt']) ?? record.serverTs;
    final endedAt = parseIso(payload['endedAt']);
    final rawSpace = optionalString(payload['spaceId'])?.trim();
    final spaceId = (rawSpace == null || rawSpace.isEmpty)
        ? personalSpaceSlug
        : rawSpace;
    final tagsJson = optionalString(payload['tagsJson']) ?? '[]';
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.syncId.equals(todoSyncId))).getSingleOrNull();

    final companion = AgentRunsCompanion(
      syncId: Value(record.id),
      todoSyncId: Value(todoSyncId),
      todoId: Value(todo?.id),
      claimToken: Value(claimToken),
      agentName: Value(agentName),
      modelId: Value(normalizeModelIdRead(payload['modelId'])),
      spaceId: Value(spaceId),
      tagsJson: Value(tagsJson),
      effortMinutesSnapshot: Value(
        normalizeEffortMinutes(optionalInt(payload['effortMinutesSnapshot'])),
      ),
      actualMinutes: Value(normalizeActualMinutesRead(payload['actualMinutes'])),
      status: Value(status.wireName),
      outcomeNotes: Value(normalizeOutcomeNotesRead(payload['outcomeNotes'])),
      startedAt: Value(startedAt),
      leaseExpiresAt: Value(leaseExpiresAt),
      endedAt: Value(endedAt),
      updatedAt: Value(updatedAt),
      serverRev: Value(record.rev),
    );
    await AgentRunWriter.applyRemote(
      db,
      tx,
      existing: existing,
      data: companion,
      incomingStatus: status,
      incomingUpdatedAt: updatedAt,
    );
    return const AppliedRemote();
  }

  Future<AppliedRemote?> _applyTaskInstanceState(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.taskInstanceStates,
    )..where((row) => row.syncId.equals(record.id))).getSingleOrNull();
    if (record.deleted) {
      if (existing == null) return null;
      await (db.delete(
        db.taskInstanceStates,
      )..where((row) => row.id.equals(existing.id))).go();
      tx.taskInstanceStateChanged(existing.id);
      return const AppliedRemote();
    }
    final payload = TaskInstanceStatePayload.fromJson(record.payload);
    if (record.id !=
        taskInstanceStateRecordId(payload.todoSyncId, payload.occurrenceId)) {
      throw const FormatException('TaskInstanceState identity mismatch');
    }
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.syncId.equals(payload.todoSyncId))).getSingleOrNull();
    final companion = TaskInstanceStatesCompanion(
      syncId: Value(record.id),
      todoSyncId: Value(payload.todoSyncId),
      todoId: Value(todo?.id),
      occurrenceId: Value(payload.occurrenceId),
      status: Value(payload.status),
      completedAt: Value(payload.completedAt),
      updatedAt: Value(payload.updatedAt),
      serverRev: Value(record.rev),
    );
    final int localId;
    if (existing == null) {
      localId = await db.into(db.taskInstanceStates).insert(companion);
    } else {
      await (db.update(
        db.taskInstanceStates,
      )..where((row) => row.id.equals(existing.id))).write(companion);
      localId = existing.id;
    }
    tx.taskInstanceStateChanged(localId);
    return const AppliedRemote();
  }

  Future<AppliedRemote?> _applyTaskAllocation(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.taskAllocations,
    )..where((row) => row.syncId.equals(record.id))).getSingleOrNull();
    if (record.deleted) {
      if (existing == null) return null;
      await TaskAllocationWriter.applyRemoteDelete(db, tx, existing.id);
      return const AppliedRemote();
    }

    final payload = TaskAllocationPayload.fromJson(record.payload);
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.syncId.equals(payload.todoSyncId))).getSingleOrNull();
    var state = payload.state.wireName;
    final completedAt = todo?.completedAt;
    var instanceCompletedAt = completedAt;
    if (todo?.rrule != null && payload.occurrenceId != null) {
      final instance =
          await (db.select(db.taskInstanceStates)..where(
                (row) =>
                    row.todoSyncId.equals(payload.todoSyncId) &
                    row.occurrenceId.equals(payload.occurrenceId!),
              ))
              .getSingleOrNull();
      instanceCompletedAt = instance?.status == 'completed'
          ? instance?.completedAt
          : null;
    }
    if (state == 'active' &&
            todo?.status == 'COMPLETED' &&
            todo?.rrule == null &&
            completedAt != null &&
            payload.startAt.toUtc().millisecondsSinceEpoch >=
                completedAt.toUtc().millisecondsSinceEpoch ||
        state == 'active' &&
            todo?.rrule != null &&
            todo?.status != 'COMPLETED' &&
            instanceCompletedAt != null &&
            payload.startAt.toUtc().millisecondsSinceEpoch >=
                instanceCompletedAt.toUtc().millisecondsSinceEpoch) {
      state = 'invalidatedByCompletion';
    }
    await TaskAllocationWriter.applyRemote(
      db,
      tx,
      existingId: existing?.id,
      data: TaskAllocationsCompanion(
        todoId: Value(todo?.id),
        todoSyncId: Value(payload.todoSyncId),
        occurrenceId: Value(payload.occurrenceId),
        startAt: Value(payload.startAt),
        endAt: Value(payload.endAt),
        state: Value(state),
        createdAt: Value(payload.createdAt),
        updatedAt: Value(payload.updatedAt),
        createdBy: Value(
          payload.createdBy ?? existing?.createdBy ?? 'human',
        ),
        lastModifiedBy: Value(
          payload.lastModifiedBy ?? existing?.lastModifiedBy ?? 'human',
        ),
        syncId: Value(record.id),
        serverRev: Value(record.rev),
      ),
    );
    return const AppliedRemote();
  }

  /// Returns true when linking [childLocalId] under [candidateParentId] would
  /// form a self-loop or an ancestor cycle (or walks into a pre-existing loop).
  Future<bool> _wouldCreateTodoCycle(
    int? childLocalId,
    int candidateParentId,
  ) async {
    if (childLocalId == null) return false;
    final visited = <int>{childLocalId};
    int? currentId = candidateParentId;
    while (currentId != null) {
      if (!visited.add(currentId)) return true;
      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(currentId!))).getSingleOrNull();
      currentId = row?.parentId;
    }
    return false;
  }

  String _normalizedTodoSpace(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty)
        ? personalSpaceSlug
        : trimmed;
  }

  /// Re-links child todos that arrived before this parent todo.
  Future<void> _relinkChildTodos(
    String parentSyncId,
    int parentLocalId, {
    required String parentSpaceId,
  }) async {
    final pending = _pendingTodoParentMap();
    if (pending.isEmpty) return;
    final normalizedParentSpace = _normalizedTodoSpace(parentSpaceId);
    final childSyncIds = [
      for (final entry in pending.entries)
        if (entry.value == parentSyncId) entry.key,
    ];
    for (final childSyncId in childSyncIds) {
      final child = await (db.select(
        db.todos,
      )..where((row) => row.syncId.equals(childSyncId))).getSingleOrNull();
      if (child == null) {
        pending.remove(childSyncId);
        continue;
      }
      // Do not overwrite a local re-parenting or an uncommitted local edit.
      if (child.parentId != null && child.parentId != parentLocalId) {
        pending.remove(childSyncId);
        continue;
      }
      final pendingLocalEdit = await (db.select(db.syncOutbox)
            ..where(
              (row) =>
                  row.type.equals(RecordType.todo.wireName) &
                  row.recordId.equals(childSyncId),
            )
            ..limit(1))
          .getSingleOrNull();
      if (pendingLocalEdit != null) {
        pending.remove(childSyncId);
        continue;
      }
      if (_normalizedTodoSpace(child.spaceId) != normalizedParentSpace) {
        debugPrint(
          'sync applier: skip cross-space parent link '
          '$childSyncId (${child.spaceId}) -> $parentSyncId ($normalizedParentSpace)',
        );
        pending.remove(childSyncId);
        continue;
      }
      if (await _wouldCreateTodoCycle(child.id, parentLocalId)) {
        debugPrint(
          'sync applier: skip cyclic parent link $childSyncId -> $parentSyncId',
        );
        pending.remove(childSyncId);
        continue;
      }
      if (child.parentId != parentLocalId) {
        await (db.update(
          db.todos,
        )..where((row) => row.id.equals(child.id))).write(
          TodosCompanion(parentId: Value(parentLocalId)),
        );
      }
      pending.remove(childSyncId);
    }
  }

  /// Re-links attachments that arrived before their event/todo parent.
  Future<void> _relinkAttachments(
    String parentType,
    String parentSyncId,
  ) async {
    if (parentSyncId.isEmpty) return;
    final int parentId;
    if (parentType == 'event') {
      final event = await (db.select(
        db.events,
      )..where((row) => row.syncId.equals(parentSyncId))).getSingleOrNull();
      if (event == null) return;
      parentId = event.id;
    } else {
      final todo = await (db.select(
        db.todos,
      )..where((row) => row.syncId.equals(parentSyncId))).getSingleOrNull();
      if (todo == null) return;
      parentId = todo.id;
    }

    final rows =
        await (db.select(db.attachments)..where(
              (row) =>
                  row.parentType.equals(parentType) &
                  row.parentSyncId.equals(parentSyncId) &
                  row.parentId.equals(parentId).not(),
            ))
            .get();
    for (final row in rows) {
      await (db.update(
        db.attachments,
      )..where((a) => a.id.equals(row.id))).write(
        AttachmentsCompanion(parentId: Value(parentId)),
      );
    }
  }

  /// A reminder can be pulled before the todo/event it belongs to. It is
  /// stored with `parentId = 0` and its sync identity; when the parent finally
  /// lands, bind it and reproject from the rule so the reminder is not silently
  /// dropped by the planner (which looks parents up by local id).
  Future<void> _relinkReminders(String parentType, String parentSyncId) async {
    if (parentSyncId.isEmpty) return;
    final int parentId;
    final DateTime? reference;
    if (parentType == 'event') {
      final event = await (db.select(
        db.events,
      )..where((row) => row.syncId.equals(parentSyncId))).getSingleOrNull();
      if (event == null) return;
      parentId = event.id;
      reference = event.startDt;
    } else {
      final todo = await (db.select(
        db.todos,
      )..where((row) => row.syncId.equals(parentSyncId))).getSingleOrNull();
      if (todo == null) return;
      parentId = todo.id;
      reference = todo.dueDate;
    }

    final rows =
        await (db.select(db.reminders)..where(
              (row) =>
                  row.parentSyncId.equals(parentSyncId) &
                  row.parentId.equals(parentId).not(),
            ))
            .get();
    for (final row in rows) {
      final offset =
          row.offsetSeconds ?? reference?.difference(row.triggerTime).inSeconds;
      final projected = offset != null && reference != null
          ? reference.subtract(Duration(seconds: offset))
          : row.triggerTime;
      await (db.update(db.reminders)..where((r) => r.id.equals(row.id))).write(
        RemindersCompanion(
          parentId: Value(parentId),
          offsetSeconds: Value(offset),
          triggerTime: Value(projected),
        ),
      );
    }
  }

  Future<bool> _parentExists(String parentType, int parentId) async {
    if (parentId == 0) return false;
    if (parentType == 'event') {
      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(parentId))).getSingleOrNull();
      return row != null;
    }
    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(parentId))).getSingleOrNull();
    return row != null;
  }

  Future<DateTime?> _parentReference(String parentType, int parentId) async {
    if (parentType == 'event') {
      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(parentId))).getSingleOrNull();
      return row?.startDt;
    }
    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(parentId))).getSingleOrNull();
    return row?.dueDate;
  }

  Future<AppliedRemote?> _applyReminder(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.reminders,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      if (existing == null) return null;
      await (db.delete(
        db.reminders,
      )..where((t) => t.id.equals(existing.id))).go();
      tx.removed(
        existing.parentType == 'event' ? RecordType.event : RecordType.todo,
        existing.parentId,
        reminderIds: [existing.id],
      );
      return const AppliedRemote();
    }

    final payload = record.payload;
    final parentType = requireString(payload, 'parentType');
    var parentSyncId = optionalString(payload['parentSyncId']);
    final triggerTime = requireDateTime(payload, 'triggerTime');
    final isTriggered = optionalBool(payload['isTriggered']) ?? false;
    final rawOffset = payload['offsetSeconds'];
    var offsetSeconds = rawOffset is int ? rawOffset : null;

    var parentId = 0;
    DateTime? parentReference;
    final lookupSyncId = parentSyncId;
    if (lookupSyncId != null && lookupSyncId.isNotEmpty) {
      if (parentType == 'event') {
        final ev = await (db.select(
          db.events,
        )..where((e) => e.syncId.equals(lookupSyncId))).getSingleOrNull();
        if (ev != null) {
          parentId = ev.id;
          parentReference = ev.startDt;
        }
      } else {
        final td = await (db.select(
          db.todos,
        )..where((t) => t.syncId.equals(lookupSyncId))).getSingleOrNull();
        if (td != null) {
          parentId = td.id;
          parentReference = td.dueDate;
        }
      }
    }
    // S-10: the parent may have been rekeyed to a canonical identity after the
    // child was queued (duplicate fold), so a payload still naming the old
    // parentSyncId must not detach the reminder from its local parent row.
    if (parentId == 0 && existing != null && existing.parentId != 0) {
      final parentMatches = await _parentExists(parentType, existing.parentId);
      if (parentMatches) {
        parentId = existing.parentId;
        parentReference = await _parentReference(parentType, parentId);
        final currentSyncId = existing.parentSyncId;
        if (currentSyncId != null && currentSyncId.isNotEmpty) {
          parentSyncId = currentSyncId;
        }
      }
    }
    // A peer running the new model sends the rule. Older payloads fall back to
    // the row's existing rule when the instant did not change, otherwise to
    // the current parent pair.
    if (offsetSeconds == null) {
      final unchangedInstant =
          existing != null &&
          existing.triggerTime.isAtSameMomentAs(triggerTime);
      offsetSeconds = unchangedInstant
          ? existing.offsetSeconds
          : parentReference?.difference(triggerTime).inSeconds;
    }

    // The row stores the projection of the rule onto the parent's current
    // reference, not the sender's instant. Using the sender's instant made the
    // result depend on whether this device had already applied the parent's
    // new reference (reminder-before-parent and parent-before-reminder
    // diverged, and a later pull re-created an already-moved time).
    final projectedTrigger = offsetSeconds != null && parentReference != null
        ? parentReference.subtract(Duration(seconds: offsetSeconds))
        : triggerTime;

    final companion = RemindersCompanion(
      parentType: Value(parentType),
      parentId: Value(parentId),
      triggerTime: Value(projectedTrigger),
      offsetSeconds: Value(offsetSeconds),
      isTriggered: Value(isTriggered),
      syncId: Value(record.id),
      parentSyncId: Value(parentSyncId),
      serverRev: Value(record.rev),
    );

    final changed =
        existing == null ||
        existing.parentType != parentType ||
        existing.parentId != parentId ||
        !existing.triggerTime.isAtSameMomentAs(projectedTrigger) ||
        existing.offsetSeconds != offsetSeconds ||
        existing.isTriggered != isTriggered;
    final int reminderId;
    if (existing == null) {
      reminderId = await db.into(db.reminders).insert(companion);
    } else {
      reminderId = existing.id;
      await (db.update(
        db.reminders,
      )..where((t) => t.id.equals(existing.id))).write(companion);
      if (changed) {
        tx.removed(
          existing.parentType == 'event' ? RecordType.event : RecordType.todo,
          existing.parentId,
          reminderIds: [existing.id],
        );
      }
    }
    tx.remoteReminderApplied(
      parentType == 'event' ? RecordType.event : RecordType.todo,
      parentId,
      reminderId,
      changed: changed,
    );
    return const AppliedRemote();
  }

  Future<AppliedRemote?> _applyTag(SyncRecord record, RecordScope tx) async {
    final existing = await (db.select(
      db.tags,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      if (existing == null) return null;
      await (db.delete(
        db.eventTags,
      )..where((t) => t.tagId.equals(existing.id))).go();
      await (db.delete(
        db.todoTags,
      )..where((t) => t.tagId.equals(existing.id))).go();
      await (db.delete(db.tags)..where((t) => t.id.equals(existing.id))).go();
      return const AppliedRemote();
    }

    final payload = record.payload;
    final name = requireString(payload, 'name');
    final color = optionalString(payload['color']) ?? '#6B7280';

    final companion = TagsCompanion(
      name: Value(name),
      color: Value(color),
      syncId: Value(record.id),
      serverRev: Value(record.rev),
    );

    if (existing == null) {
      // Check if a tag with this name already exists without a syncId
      final byName = await (db.select(
        db.tags,
      )..where((t) => t.name.equals(name))).getSingleOrNull();
      if (byName != null) {
        await (db.update(
          db.tags,
        )..where((t) => t.id.equals(byName.id))).write(companion);
      } else {
        await db.into(db.tags).insert(companion);
      }
    } else {
      await (db.update(
        db.tags,
      )..where((t) => t.id.equals(existing.id))).write(companion);
    }
    return const AppliedRemote();
  }

  Future<AppliedRemote?> _applyTagAssociation(
    SyncRecord record,
    RecordScope tx,
  ) async {
    if (await _tryApplyTagAssociation(record)) {
      _pendingAssociations().remove(record.id);
      return const AppliedRemote();
    }
    // The tag or parent row has not been applied yet (the server orders
    // records by write seq, which need not match their dependency order).
    // Park the association until a later record brings the missing side in.
    _pendingAssociations()[record.id] = record;
    return null;
  }

  Future<void> _flushPendingTagAssociations() async {
    final pending = _pendingAssociations();
    if (pending.isEmpty) return;
    for (final record in List<SyncRecord>.of(pending.values)) {
      if (await _tryApplyTagAssociation(record)) {
        pending.remove(record.id);
      }
    }
  }

  /// Returns false when the tag or the parent row is not on this device yet.
  Future<bool> _tryApplyTagAssociation(SyncRecord record) async {
    final payload = record.payload;
    final parentType = requireString(payload, 'parentType');
    final parentSyncId = requireString(payload, 'parentSyncId');
    final tagSyncId = requireString(payload, 'tagSyncId');

    final tag = await (db.select(
      db.tags,
    )..where((t) => t.syncId.equals(tagSyncId))).getSingleOrNull();
    if (tag == null) return false;

    if (parentType == 'event') {
      final ev = await (db.select(
        db.events,
      )..where((e) => e.syncId.equals(parentSyncId))).getSingleOrNull();
      if (ev == null) return false;
      if (record.deleted) {
        await (db.delete(
          db.eventTags,
        )..where((t) => t.eventId.equals(ev.id) & t.tagId.equals(tag.id))).go();
      } else {
        await db
            .into(db.eventTags)
            .insertOnConflictUpdate(
              EventTagsCompanion(
                eventId: Value(ev.id),
                tagId: Value(tag.id),
                syncId: Value(record.id),
                serverRev: Value(record.rev),
              ),
            );
      }
    } else {
      final td = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals(parentSyncId))).getSingleOrNull();
      if (td == null) return false;
      if (record.deleted) {
        await (db.delete(
          db.todoTags,
        )..where((t) => t.todoId.equals(td.id) & t.tagId.equals(tag.id))).go();
      } else {
        await db
            .into(db.todoTags)
            .insertOnConflictUpdate(
              TodoTagsCompanion(
                todoId: Value(td.id),
                tagId: Value(tag.id),
                syncId: Value(record.id),
                serverRev: Value(record.rev),
              ),
            );
      }
    }
    return true;
  }

  Future<AppliedRemote?> _applyAttachment(
    SyncRecord record,
    RecordScope tx,
  ) async {
    final existing = await (db.select(
      db.attachments,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();

    if (record.deleted) {
      if (existing == null) return null;
      await (db.delete(
        db.attachments,
      )..where((t) => t.id.equals(existing.id))).go();
      return const AppliedRemote();
    }

    final payload = record.payload;
    final parentType = requireString(payload, 'parentType');
    final parentSyncId = optionalString(payload['parentSyncId']);
    final fileName = requireString(payload, 'fileName');
    final fileSize = optionalInt(payload['fileSize']) ?? 0;
    final mimeType = optionalString(payload['mimeType']);
    final serverFileRef = optionalString(payload['serverFileRef']);

    var parentId = 0;
    var resolvedParentSyncId = parentSyncId;
    final lookupSyncId = parentSyncId;
    if (lookupSyncId != null && lookupSyncId.isNotEmpty) {
      if (parentType == 'event') {
        final ev = await (db.select(
          db.events,
        )..where((e) => e.syncId.equals(lookupSyncId))).getSingleOrNull();
        if (ev != null) parentId = ev.id;
      } else {
        final td = await (db.select(
          db.todos,
        )..where((t) => t.syncId.equals(lookupSyncId))).getSingleOrNull();
        if (td != null) parentId = td.id;
      }
    }
    // S-10: the parent may have been rekeyed to a canonical identity after
    // this child was queued; a stale payload must not detach the child from
    // its local parent row.
    if (parentId == 0 && existing != null && existing.parentId != 0) {
      if (await _parentExists(parentType, existing.parentId)) {
        parentId = existing.parentId;
        final currentSyncId = existing.parentSyncId;
        if (currentSyncId != null && currentSyncId.isNotEmpty) {
          resolvedParentSyncId = currentSyncId;
        }
      }
    }

    final companion = AttachmentsCompanion(
      parentType: Value(parentType),
      parentId: Value(parentId),
      filePath: Value(existing?.filePath ?? ''),
      fileName: Value(fileName),
      fileSize: Value(fileSize),
      mimeType: Value(mimeType),
      syncId: Value(record.id),
      parentSyncId: Value(resolvedParentSyncId),
      serverFileRef: Value(serverFileRef),
      serverRev: Value(record.rev),
    );

    if (existing == null) {
      await db.into(db.attachments).insert(companion);
    } else {
      await (db.update(
        db.attachments,
      )..where((t) => t.id.equals(existing.id))).write(companion);
    }
    return const AppliedRemote();
  }
}
