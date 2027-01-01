import 'dart:convert';
import 'dart:math' as math;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark/domain/utils/effort.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

const Uuid _agentRunUuid = Uuid();

/// Domain writer for `agent_runs` execution-history rows.
///
/// Enforces contract validation (`dayspark_contracts`), terminal-state
/// immutability, and transactional `SyncOutbox` enqueueing inside a
/// [RecordScope].
final class AgentRunWriter {
  const AgentRunWriter._();

  static Future<int> create(
    AppDatabase db,
    RecordScope tx, {
    String? syncId,
    required String todoSyncId,
    int? todoId,
    required String claimToken,
    required String agentName,
    String? modelId,
    String spaceId = personalSpaceSlug,
    List<String> tags = const [],
    int? effortMinutesSnapshot,
    double? actualMinutes,
    AgentRunStatus status = AgentRunStatus.running,
    String? outcomeNotes,
    required DateTime startedAt,
    required DateTime leaseExpiresAt,
    DateTime? endedAt,
    DateTime? updatedAt,
  }) async {
    final normalizedTodoSyncId = todoSyncId.trim();
    if (normalizedTodoSyncId.isEmpty) {
      throw const FormatException('invalid todoSyncId: must not be empty');
    }
    final normalizedAgent = normalizeAgentNameWire(agentName);
    if (normalizedAgent == null) {
      throw const FormatException('invalid agentName: must not be empty');
    }
    final normalizedToken = normalizeClaimTokenWire(claimToken);
    if (normalizedToken == null) {
      throw const FormatException('invalid claimToken: must not be empty');
    }
    final normalizedModel = normalizeModelIdWire(modelId);
    final normalizedNotes = normalizeOutcomeNotesWire(outcomeNotes);
    final normalizedActual = normalizeActualMinutesWire(actualMinutes);
    final normalizedSpace = spaceId.trim().isEmpty
        ? personalSpaceSlug
        : spaceId.trim();
    final effectiveSyncId = (syncId == null || syncId.trim().isEmpty)
        ? _agentRunUuid.v7()
        : syncId.trim();
    final startedUtc = startedAt.toUtc();
    final leaseUtc = leaseExpiresAt.toUtc();
    final endedUtc = endedAt?.toUtc();
    final updatedUtc = (updatedAt ?? startedUtc).toUtc();

    final id = await db
        .into(db.agentRuns)
        .insert(
          AgentRunsCompanion.insert(
            syncId: effectiveSyncId,
            todoSyncId: normalizedTodoSyncId,
            todoId: Value(todoId),
            claimToken: normalizedToken,
            agentName: normalizedAgent,
            modelId: Value(normalizedModel),
            spaceId: Value(normalizedSpace),
            tagsJson: Value(jsonEncode(tags)),
            effortMinutesSnapshot: Value(
              normalizeEffortMinutes(effortMinutesSnapshot),
            ),
            actualMinutes: Value(normalizedActual),
            status: status.wireName,
            outcomeNotes: Value(normalizedNotes),
            startedAt: startedUtc,
            leaseExpiresAt: leaseUtc,
            endedAt: Value(endedUtc),
            updatedAt: updatedUtc,
          ),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.agentRun, id);
    return id;
  }

  static Future<bool> renewLease(
    AppDatabase db,
    RecordScope tx, {
    required String syncId,
    required DateTime leaseExpiresAt,
    DateTime? now,
  }) async {
    final existing = await (db.select(
      db.agentRuns,
    )..where((row) => row.syncId.equals(syncId))).getSingleOrNull();
    if (existing == null) return false;
    if (agentRunStatusFromRead(existing.status) != AgentRunStatus.running) {
      return false;
    }
    final updatedUtc = (now ?? DateTime.now()).toUtc();
    await (db.update(db.agentRuns)
          ..where((row) => row.id.equals(existing.id)))
        .write(
          AgentRunsCompanion(
            leaseExpiresAt: Value(leaseExpiresAt.toUtc()),
            updatedAt: Value(updatedUtc),
          ),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.agentRun, existing.id);
    return true;
  }

  static Future<bool> settle(
    AppDatabase db,
    RecordScope tx, {
    required String syncId,
    required AgentRunStatus status,
    int? effortMinutesSnapshot,
    double? actualMinutes,
    String? outcomeNotes,
    DateTime? endedAt,
    DateTime? now,
  }) async {
    if (!status.isTerminal) {
      throw const FormatException('settle requires a terminal AgentRunStatus');
    }
    final existing = await (db.select(
      db.agentRuns,
    )..where((row) => row.syncId.equals(syncId))).getSingleOrNull();
    if (existing == null) return false;
    final currentStatus = agentRunStatusFromRead(existing.status);
    final effectiveNow = (now ?? DateTime.now()).toUtc();
    if (currentStatus != null &&
        currentStatus.isTerminal &&
        effectiveNow.isBefore(existing.updatedAt.toUtc())) {
      return false;
    }
    final effectiveEnded = (endedAt ?? effectiveNow).toUtc();
    final explicitActual = normalizeActualMinutesWire(actualMinutes);
    final resolvedActual = explicitActual ??
        (status == AgentRunStatus.completed
            ? math.max(
                0.1,
                effectiveEnded
                        .difference(existing.startedAt.toUtc())
                        .inMilliseconds /
                    60000.0,
              )
            : existing.actualMinutes);
    final resolvedEffort = effortMinutesSnapshot != null
        ? normalizeEffortMinutes(effortMinutesSnapshot)
        : existing.effortMinutesSnapshot;
    final resolvedNotes = outcomeNotes != null
        ? normalizeOutcomeNotesWire(outcomeNotes)
        : existing.outcomeNotes;
    await (db.update(db.agentRuns)
          ..where((row) => row.id.equals(existing.id)))
        .write(
          AgentRunsCompanion(
            status: Value(status.wireName),
            effortMinutesSnapshot: Value(resolvedEffort),
            actualMinutes: Value(resolvedActual),
            outcomeNotes: Value(resolvedNotes),
            endedAt: Value(effectiveEnded),
            updatedAt: Value(effectiveNow),
          ),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.agentRun, existing.id);
    return true;
  }

  /// Settles all `running` runs belonging to a todo lease that is being
  /// forcibly released. Matches by `claimToken` first, falling back to
  /// `todoId` / `todoSyncId` so corrupted partial rows are also cleaned up.
  static Future<int> forceReleaseRunningForTodo(
    AppDatabase db,
    RecordScope tx, {
    required int todoId,
    required String? todoSyncId,
    required String? claimToken,
    required DateTime now,
    String outcomeNotes = 'force released by user',
  }) async {
    final token = claimToken?.trim();
    final hasToken = token != null && token.isNotEmpty;
    final hasTodoSync = todoSyncId != null && todoSyncId.isNotEmpty;
    final candidates =
        await (db.select(db.agentRuns)..where(
              (row) =>
                  row.status.equals(AgentRunStatus.running.wireName) &
                  ((hasToken
                          ? row.claimToken.equals(token)
                          : const Constant(false)) |
                      row.todoId.equals(todoId) |
                      (hasTodoSync
                          ? row.todoSyncId.equals(todoSyncId)
                          : const Constant(false))),
            ))
            .get();
    for (final run in candidates) {
      await settle(
        db,
        tx,
        syncId: run.syncId,
        status: AgentRunStatus.forceReleased,
        outcomeNotes: outcomeNotes,
        endedAt: now,
        now: now,
      );
    }
    return candidates.length;
  }

  static Future<List<AgentRun>> forTodos(
    AppDatabase db,
    List<int> todoIds,
    List<String> todoSyncIds,
  ) {
    if (todoIds.isEmpty && todoSyncIds.isEmpty) {
      return Future.value(const <AgentRun>[]);
    }
    return (db.select(db.agentRuns)..where(
          (row) =>
              (todoIds.isEmpty
                  ? const Constant(false)
                  : row.todoId.isIn(todoIds)) |
              (todoSyncIds.isEmpty
                  ? const Constant(false)
                  : row.todoSyncId.isIn(todoSyncIds)),
        ))
        .get();
  }

  /// Deletes the provided `agent_runs` rows locally (no outbox enqueue).
  static Future<void> deleteRows(AppDatabase db, List<AgentRun> runs) async {
    if (runs.isEmpty) return;
    final ids = runs.map((row) => row.id).toList();
    await (db.delete(db.agentRuns)..where((row) => row.id.isIn(ids))).go();
  }

  /// Applies a remote `agent_run` record without echoing to the outbox.
  ///
  /// Enforces terminal-state immutability: a terminal status may never revert
  /// to `running`, and an older terminal update cannot overwrite a newer one.
  static Future<bool> applyRemote(
    AppDatabase db,
    RecordScope tx, {
    required AgentRun? existing,
    required AgentRunsCompanion data,
    required AgentRunStatus incomingStatus,
    required DateTime incomingUpdatedAt,
  }) async {
    if (existing == null) {
      await db.into(db.agentRuns).insert(data);
      return true;
    }
    final existingStatus = agentRunStatusFromRead(existing.status);
    final incomingUtc = incomingUpdatedAt.toUtc();
    final existingUtc = existing.updatedAt.toUtc();
    if (existingStatus != null && existingStatus.isTerminal) {
      if (!incomingStatus.isTerminal) {
        return false;
      }
      if (incomingUtc.isBefore(existingUtc)) {
        return false;
      }
    } else if (!incomingStatus.isTerminal && incomingUtc.isBefore(existingUtc)) {
      return false;
    }
    await (db.update(db.agentRuns)
          ..where((row) => row.id.equals(existing.id)))
        .write(data);
    return true;
  }

  static Future<bool> applyRemoteDelete(
    AppDatabase db,
    RecordScope tx,
    int localId,
  ) async {
    final deleted = await (db.delete(
      db.agentRuns,
    )..where((row) => row.id.equals(localId))).go();
    return deleted > 0;
  }
}
