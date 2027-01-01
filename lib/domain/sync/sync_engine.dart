import 'dart:async';
import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';

import 'sync_api_client.dart';
import 'exponential_backoff.dart';
import 'sync_applier.dart';
import 'sync_config.dart';
import 'sync_fold.dart';
import 'sync_outbox.dart';
import 'sync_payload.dart';

enum SyncPhase { idle, pushing, pulling, error }

/// Why the last round failed, in the terms §17.3 asks the account screen to
/// speak: a dead network is not an error the user can fix, and a rejected
/// credential is not "offline".
enum SyncFailure {
  /// No usable connection: local work continues and will sync later.
  offline,

  /// The server refused the credential (401/403) — the user must sign in.
  authRequired,

  /// Anything else the user cannot act on from this screen.
  other,
}

class SyncStatus {
  const SyncStatus({
    this.phase = SyncPhase.idle,
    this.lastError,
    this.lastFailure,
    this.lastSyncAt,
    this.lastRejected = const [],
  });

  final SyncPhase phase;
  final String? lastError;
  final SyncFailure? lastFailure;
  final DateTime? lastSyncAt;

  /// Op verdict codes from the most recent push — `rejected` ops are
  /// dropped (and surfaced here) instead of failing the round.
  final List<String> lastRejected;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncStatus &&
          other.phase == phase &&
          other.lastError == lastError &&
          other.lastFailure == lastFailure &&
          other.lastSyncAt == lastSyncAt &&
          _listEq(other.lastRejected, lastRejected));

  @override
  int get hashCode => Object.hash(
        phase,
        lastError,
        lastFailure,
        lastSyncAt,
        Object.hashAll(lastRejected),
      );

  static bool _listEq(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Serialized sync rounds: drain outbox → push → adopt watermark → pull
/// until hasMore. Errors back off 1s → 60s and retry; triggers (outbox
/// writes, remote cursor signals, connectivity regain) coalesce into one
/// queued round.
class SyncEngine {
  SyncEngine({
    required this.db,
    required this.api,
    required this.cursorStore,
    required this.tokenStore,
    required this.snapshots,
    required this.deviceId,
    SyncApplier? applier,
    Future<void> Function()? beforeRound,
    this.maxPushOps = defaultMaxPushOps,
    this.maxPushBytes = defaultMaxPushBytes,
  }) : assert(maxPushOps > 0),
       assert(maxPushBytes > 0),
       _applier = applier ?? SyncApplier(db),
       _beforeRound = beforeRound {
    _statusController = StreamController<SyncStatus>.broadcast(
      onListen: () => _statusController.add(_status),
    );
  }

  /// Default per-request operation count cap for `/sync/push`.
  static const int defaultMaxPushOps = 100;

  /// Default per-request serialized UTF-8 byte cap for `/sync/push` (192 KiB),
  /// staying comfortably below legacy 256 KiB server limits. A single op that
  /// exceeds this cap is still sent alone so it never stalls the queue.
  static const int defaultMaxPushBytes = 192 * 1024;

  static const List<String> _clientCapabilities = [
    SyncCapability.taskAllocationV1,
    SyncCapability.todoRecurrenceV1,
    SyncCapability.taskInstanceStateV1,
    SyncCapability.reminderTagAttachmentV1,
    SyncCapability.calendarV1,
    SyncCapability.todoEffortV1,
    SyncCapability.todoAiAutonomyV1,
    SyncCapability.spaceV1,
    SyncCapability.agentDispatchV1,
  ];

  final AppDatabase db;
  final SyncApiClient api;
  final SyncCursorStore cursorStore;
  final SyncTokenStore tokenStore;

  /// Last-known server payload per record — diffs push ops down to the
  /// fields this device actually changed (see [dirtyFields]).
  final SyncSnapshotStore snapshots;
  final String deviceId;
  final int maxPushOps;
  final int maxPushBytes;
  final SyncApplier _applier;

  /// Runs before the outbox is read, so work it enqueues (attachment blob
  /// uploads) rides the same round instead of needing a follow-up. Must not
  /// throw — a round is not the place to surface side-work failures.
  final Future<void> Function()? _beforeRound;

  SyncStatus _status = const SyncStatus();
  late final StreamController<SyncStatus> _statusController;
  StreamSubscription? _outboxSub;
  Timer? _retryTimer;
  Timer? _outboxKickTimer;
  bool _started = false;
  bool _stopped = false;
  bool _roundRunning = false;
  bool _roundQueued = false;
  final ExponentialBackoff _backoff = ExponentialBackoff(
    initialSeconds: 1,
    maxSeconds: 60,
  );

  SyncStatus get status => _status;

  Stream<SyncStatus> get statusStream => _statusController.stream;

  /// True between a successful start() and stop() — the foreground
  /// poller gates on this so a logged-out provider build never arms it.
  bool get isRunning => _started && !_stopped;

  /// Wires the outbox trigger and runs the first round. No-ops until
  /// tokens exist ("engine runs only when configured"): T6 login writes
  /// the token pair and invalidates the engine provider to (re)start.
  Future<void> start() async {
    if (_started || _stopped) return;
    if (!await tokenStore.isConfigured()) return;
    if (_stopped) return;
    _started = true;
    _outboxSub = db
        .tableUpdates(TableUpdateQuery.onTable(db.syncOutbox))
        .listen((_) => _onOutboxEvent());
    await requestRound();
  }

  Future<void> stop() async {
    _stopped = true;
    _retryTimer?.cancel();
    _outboxKickTimer?.cancel();
    await _outboxSub?.cancel();
    if (!_statusController.isClosed) await _statusController.close();
  }

  /// SSE / connectivity seam: run a round when the remote head moved past
  /// our stored watermark.
  Future<void> notifyRemoteCursor(int cursor) async {
    if (_stopped) return;
    final stored = await cursorStore.read() ?? 0;
    if (_stopped) return;
    if (cursor > stored) await requestRound();
  }

  /// SSE self-heal, called with the INITIAL head signal of each
  /// (re)connection. WHY: the server may have been restored from a backup
  /// OLDER than this client — its head then sits BELOW our stored
  /// watermark, and pull (which only returns seq > cursor) would return
  /// nothing forever: a silent permanent stall. Rewind the cursor to the
  /// server head and round from there so post-restore changes flow again.
  /// Later signals are forward advances and must never rewind — only the
  /// initial head of a connection may.
  Future<void> adoptServerHead(int serverHead) async {
    if (_stopped) return;
    final stored = await cursorStore.read();
    if (_stopped || stored == null || serverHead >= stored) return;
    await cursorStore.write(serverHead);
    if (_stopped) return;
    await requestRound();
  }

  /// Coalesces concurrent triggers: one round runs, at most one follow-up
  /// is queued behind it.
  Future<void> requestRound() async {
    if (!_started || _stopped) return;
    if (_roundRunning) {
      _roundQueued = true;
      return;
    }
    _roundRunning = true;
    try {
      do {
        _roundQueued = false;
        final ok = await _runRound();
        if (!ok || _stopped) break;
      } while (_roundQueued && !_stopped);
    } finally {
      _roundRunning = false;
    }
  }

  void _onOutboxEvent() {
    // Debounced so the round's own drain writes (baseline enqueue, op
    // drops) settle first: re-kick only when ops are still pending once
    // the burst goes quiet — fresh mid-round enqueues queue the next round.
    _outboxKickTimer?.cancel();
    _outboxKickTimer = Timer(const Duration(milliseconds: 50), () async {
      if (_stopped || !_started) return;
      final pending = await (db.select(db.syncOutbox)).get();
      if (_stopped || !_started) return;
      if (pending.isNotEmpty) await requestRound();
    });
  }

  Future<bool> _runRound() async {
    if (_stopped) return false;
    try {
      final beforeRound = _beforeRound;
      if (beforeRound != null) {
        try {
          await beforeRound();
        } catch (e) {
          debugPrint('sync: pre-round work failed: $e');
        }
        if (_stopped) return false;
      }

      _emit(
        SyncStatus(
          phase: SyncPhase.pushing,
          lastSyncAt: _status.lastSyncAt,
          lastRejected: _status.lastRejected,
        ),
      );

      final storedCursor = await cursorStore.read();
      if (_stopped) return false;
      if (storedCursor == null) {
        // First configure: give pre-existing rows an identity + op so
        // local history reaches the server at least once.
        await _baselineSweep();
        if (_stopped) return false;
      }
      final cursor = storedCursor ?? 0;

      final serverCapabilities = (await api.fetchServerCapabilities())
          .capabilities
          .toSet();
      if (_stopped) return false;
      final taskAllocationEnabled = serverCapabilities.contains(
        SyncCapability.taskAllocationV1,
      );
      final todoRecurrenceEnabled = serverCapabilities.contains(
        SyncCapability.todoRecurrenceV1,
      );
      final taskInstanceStateEnabled = serverCapabilities.contains(
        SyncCapability.taskInstanceStateV1,
      );
      final reminderTagAttachmentEnabled = serverCapabilities.contains(
        SyncCapability.reminderTagAttachmentV1,
      );
      final agentDispatchEnabled = serverCapabilities.contains(
        SyncCapability.agentDispatchV1,
      );
      final priorTaskAllocationEnabled = await cursorStore
          .readTaskAllocationCapabilityState();
      final capabilityBackfill =
          taskAllocationEnabled && priorTaskAllocationEnabled != true;
      final priorTodoRecurrenceEnabled = await cursorStore
          .readTodoRecurrenceCapabilityState();
      final todoRecurrenceBackfill =
          todoRecurrenceEnabled && priorTodoRecurrenceEnabled != true;
      final priorTaskInstanceStateEnabled = await cursorStore
          .readTaskInstanceStateCapabilityState();
      final taskInstanceStateBackfill =
          taskInstanceStateEnabled && priorTaskInstanceStateEnabled != true;
      final priorReminderTagAttachmentEnabled = await cursorStore
          .readReminderTagAttachmentCapabilityState();
      final reminderTagAttachmentBackfill =
          reminderTagAttachmentEnabled &&
          priorReminderTagAttachmentEnabled != true;
      final priorAgentDispatchEnabled = await cursorStore
          .readAgentDispatchCapabilityState();
      final agentDispatchBackfill =
          agentDispatchEnabled && priorAgentDispatchEnabled != true;
      final calendarEntityEnabled = serverCapabilities.contains(
        SyncCapability.calendarV1,
      );
      final priorCalendarEntityEnabled = await cursorStore
          .readCalendarEntityState();
      final calendarEntityBackfill =
          calendarEntityEnabled && priorCalendarEntityEnabled != true;
      if (calendarEntityBackfill) {
        // One-time push of the calendars that predate calendar sync. Their
        // events already reached the server (with a calendarSyncId), but the
        // calendars themselves never did — without this the other device has
        // no name, colour or Default flag to apply.
        await _calendarEntitySweep();
      }
      final priorEventTimezoneBackfill = await cursorStore
          .readEventTimezoneBackfillState();
      final eventTimezoneBackfill = priorEventTimezoneBackfill != true;
      if (eventTimezoneBackfill) {
        // Legacy recurring events synced before payload.timezone existed
        // would otherwise expand in UTC on the server while this device
        // expands them in local wall clock. Backfill the zone once from the
        // last-known server payload; later pulls self-heal per record.
        await _eventTimezoneBackfillSweep();
      }
      final roundCursor =
          capabilityBackfill ||
              todoRecurrenceBackfill ||
              taskInstanceStateBackfill ||
              reminderTagAttachmentBackfill ||
              agentDispatchBackfill ||
              calendarEntityBackfill
          ? 0
          : cursor;

      // --- push ---
      if (_stopped) return false;
      final entries = await (db.select(
        db.syncOutbox,
      )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
      if (_stopped) return false;
      final (ops, converged) = await _buildOps(
        entries,
        serverCapabilities: serverCapabilities,
      );
      if (_stopped) return false;
      if (converged.isNotEmpty) {
        // Local row already equals the last-known server truth — nothing
        // to send (an empty upsert would be rejected by the server).
        await _dropOps(converged);
        if (_stopped) return false;
      }
      final recordIdByOp = {for (final e in entries) e.opId: e.recordId};
      final batches = _partitionOps(ops, cursor: roundCursor);
      final droppedOpIds = <String>{};
      final rejected = <String>[];
      var nextCursor = roundCursor;

      // Commit each batch immediately so mid-round failures or stop() keep
      // already-pushed progress. On 413 from an older server, split a
      // multi-op batch in half and retry in place without advancing.
      var index = 0;
      while (index < batches.length) {
        if (_stopped) return false;
        final rawBatch = batches[index];
        final batch = droppedOpIds.isEmpty
            ? rawBatch
            : rawBatch.where((op) => !droppedOpIds.contains(op.opId)).toList();
        if (rawBatch.isNotEmpty && batch.isEmpty) {
          index++;
          continue;
        }

        final PushResponse push;
        try {
          push = await api.push(
            PushRequest(
              deviceId: deviceId,
              ops: batch,
              cursor: nextCursor,
              capabilities: _clientCapabilities,
            ),
          );
        } on SyncApiException catch (e) {
          if (e.statusCode == 413 && batch.length > 1) {
            final mid = batch.length ~/ 2;
            batches.replaceRange(index, index + 1, [
              batch.sublist(0, mid),
              batch.sublist(mid),
            ]);
            continue;
          }
          rethrow;
        }
        if (_stopped) return false;

        final batchDropped = <String>{};
        final batchRejected = <String>[];
        await RecordScope.run(db, (tx) async {
          if (_stopped) throw const _SyncStopped();
          // Results are applied in two passes: the duplicate parent first, so a
          // child op answered `applied` in the same round (e.g. the guest's tag
          // link) lands on the already-folded row instead of re-creating the
          // obsolete identity.
          final ordered = [
            ...push.results.where((r) => r.status == OpStatus.duplicate),
            ...push.results.where((r) => r.status != OpStatus.duplicate),
          ];
          final acknowledged = <String, int>{
            for (final r in push.results)
              if (r.serverRecord != null &&
                  r.status != OpStatus.rejected &&
                  r.status != OpStatus.duplicate)
                r.serverRecord!.id: r.serverRecord!.rev,
          };
          for (final result in ordered) {
            if (_stopped) throw const _SyncStopped();
            switch (result.status) {
              case OpStatus.applied:
              case OpStatus.duplicate:
                if (result.serverRecord != null) {
                  await _applyRemote(
                    result.serverRecord!,
                    tx,
                    acknowledged: acknowledged,
                  );
                }
                await _dropOps([result.opId]);
                batchDropped.add(result.opId);
              case OpStatus.conflict:
                // Server wins: overwrite local with serverRecord and drop
                // this record's pending ops from the push snapshot. Ops
                // enqueued after the snapshot (in-flight race) survive and
                // push their newer payload next round.
                if (result.serverRecord != null) {
                  await _applyRemote(
                    result.serverRecord!,
                    tx,
                    acknowledged: acknowledged,
                  );
                }
                final recordId =
                    recordIdByOp[result.opId] ?? result.serverRecord?.id;
                final snapshotIds = [
                  if (recordId != null)
                    for (final e in entries)
                      if (e.recordId == recordId) e.opId,
                ];
                final toDrop = snapshotIds.isNotEmpty
                    ? snapshotIds
                    : [result.opId];
                await _dropOps(toDrop);
                batchDropped.addAll(toDrop);
              case OpStatus.rejected:
                await _dropOps([result.opId]);
                batchDropped.add(result.opId);
                batchRejected.add(result.code ?? 'rejected');
            }
          }
          // Watermark rule: piggyback covers everything (oldCursor, push.cursor];
          // applying it and adopting push.cursor together keeps no gap.
          for (final record in push.piggyback) {
            if (_stopped) throw const _SyncStopped();
            await _applyRemote(record, tx);
          }
          if (_stopped) throw const _SyncStopped();
          await cursorStore.write(push.cursor);
        });
        droppedOpIds.addAll(batchDropped);
        rejected.addAll(batchRejected);
        nextCursor = push.cursor;
        if (_stopped) return false;
        index++;
      }

      // --- pull ---
      _emit(
        SyncStatus(
          phase: SyncPhase.pulling,
          lastSyncAt: _status.lastSyncAt,
          lastRejected: rejected,
        ),
      );
      while (true) {
        if (_stopped) return false;
        final before = await cursorStore.read() ?? 0;
        if (_stopped) return false;
        final pull = await api.pull(before);
        if (_stopped) return false;
        await RecordScope.run(db, (tx) async {
          if (_stopped) throw const _SyncStopped();
          for (final change in pull.changes) {
            if (_stopped) throw const _SyncStopped();
            await _applyRemote(change, tx);
          }
          if (_stopped) throw const _SyncStopped();
          await cursorStore.write(pull.nextCursor);
        });
        if (_stopped) return false;
        if (!pull.hasMore) break;
        if (pull.nextCursor <= before) {
          debugPrint('sync: pull cursor did not advance, stopping');
          break;
        }
      }

      // Commit only after the complete push/pull round succeeds. If the
      // capability was newly enabled, the round started at zero and scanned
      // the server's current snapshot (including tombstones).
      if (_stopped) return false;
      await cursorStore.writeTaskAllocationCapabilityState(
        taskAllocationEnabled,
      );
      await cursorStore.writeTodoRecurrenceCapabilityState(
        todoRecurrenceEnabled,
      );
      await cursorStore.writeTaskInstanceStateCapabilityState(
        taskInstanceStateEnabled,
      );
      await cursorStore.writeReminderTagAttachmentCapabilityState(
        reminderTagAttachmentEnabled,
      );
      await cursorStore.writeAgentDispatchCapabilityState(agentDispatchEnabled);
      await cursorStore.writeCalendarEntityState(calendarEntityEnabled);
      await cursorStore.writeEventTimezoneBackfillState(true);
      if (_stopped) return false;

      _backoff.reset();
      _emit(
        SyncStatus(
          phase: SyncPhase.idle,
          lastSyncAt: DateTime.now(),
          lastRejected: rejected,
        ),
      );
      return true;
    } on _SyncStopped {
      return false;
    } catch (e) {
      if (_stopped) return false;
      _emit(
        SyncStatus(
          phase: SyncPhase.error,
          lastError: '$e',
          lastFailure: _classifyFailure(e),
          lastSyncAt: _status.lastSyncAt,
          lastRejected: _status.lastRejected,
        ),
      );
      _scheduleRetry();
      return false;
    }
  }

  /// Classifies a round failure for the account screen. Status 0 is a
  /// connection-level failure (no response at all); 401/403 is the server
  /// refusing the credential.
  static SyncFailure _classifyFailure(Object error) {
    if (error is SyncTransportException) {
      return error.statusCode == 0
          ? SyncFailure.offline
          : SyncFailure.other;
    }
    if (error is SyncApiException) {
      return error.statusCode == 401 || error.statusCode == 403
          ? SyncFailure.authRequired
          : SyncFailure.other;
    }
    return SyncFailure.other;
  }

  List<List<PushOp>> _partitionOps(List<PushOp> ops, {required int cursor}) {
    if (ops.isEmpty) return [const <PushOp>[]];
    final envelopeBytes = _jsonUtf8Length(
      PushRequest(
        deviceId: deviceId,
        ops: const [],
        cursor: cursor,
        capabilities: _clientCapabilities,
      ).toJson(),
    );
    final batches = <List<PushOp>>[];
    var current = <PushOp>[];
    var currentBytes = envelopeBytes;

    for (final op in ops) {
      final opBytes = _jsonUtf8Length(op.toJson());
      final projectedBytes = currentBytes + (current.isEmpty ? 0 : 1) + opBytes;
      final exceedsCount = current.length >= maxPushOps;
      final exceedsBytes = current.isNotEmpty && projectedBytes > maxPushBytes;
      if (exceedsCount || exceedsBytes) {
        batches.add(current);
        current = <PushOp>[];
        currentBytes = envelopeBytes;
      }
      currentBytes += (current.isEmpty ? 0 : 1) + opBytes;
      current.add(op);
    }
    if (current.isNotEmpty) {
      batches.add(current);
    }
    return batches;
  }

  static int _jsonUtf8Length(Object value) =>
      utf8.encode(jsonEncode(value)).length;

  Future<(List<PushOp>, List<String>)> _buildOps(
    List<SyncOutboxEntry> entries, {
    required Set<String> serverCapabilities,
  }) async {
    final ops = <PushOp>[];
    final converged = <String>[];
    for (final entry in entries) {
      final type = recordTypeFromJson(entry.type, 'outbox type');
      if (type == RecordType.taskAllocation &&
          !serverCapabilities.contains(SyncCapability.taskAllocationV1)) {
        continue;
      }
      if (type == RecordType.taskInstanceState &&
          !serverCapabilities.contains(SyncCapability.taskInstanceStateV1)) {
        continue;
      }
      if (_reminderTagAttachmentTypes.contains(type) &&
          !serverCapabilities.contains(
            SyncCapability.reminderTagAttachmentV1,
          )) {
        continue;
      }
      if (type == RecordType.calendar &&
          !serverCapabilities.contains(SyncCapability.calendarV1)) {
        continue;
      }
      if (type == RecordType.space &&
          !serverCapabilities.contains(SyncCapability.spaceV1)) {
        continue;
      }
      final agentDispatchSupported = serverCapabilities.contains(
        SyncCapability.agentDispatchV1,
      );
      if (type == RecordType.agentRun && !agentDispatchSupported) {
        continue;
      }
      var baseRev = entry.baseRev;
      var fields = entry.payloadJson == null
          ? null
          : jsonDecode(entry.payloadJson!) as Map<String, dynamic>;
      if (entry.op == OpType.upsert.name) {
        // baseRev is the record's CURRENT last-known server rev — the
        // applier may have advanced it after this op was enqueued.
        baseRev = await _liveServerRev(type, entry.recordId) ?? baseRev;
        final snapshot = await snapshots.read(entry.recordId);
        if (snapshot != null &&
            fields != null &&
            type != RecordType.taskInstanceState) {
          final dirty = dirtyFields(fields, snapshot.payload);
          if (dirty.isEmpty) {
            converged.add(entry.opId);
            continue;
          }
          fields = dirty;
        }
        // Older servers reject todo ops carrying lease keys without
        // agent_dispatch_v1. Strip them here; if the op was lease-only, keep
        // it queued until the server advertises the capability.
        if (type == RecordType.todo &&
            !agentDispatchSupported &&
            fields != null) {
          final hadLeaseKey = fields.keys.any(todoAgentLeaseFields.contains);
          if (hadLeaseKey) {
            fields = Map<String, dynamic>.from(fields)
              ..removeWhere((key, _) => todoAgentLeaseFields.contains(key));
            if (fields.isEmpty) {
              continue;
            }
          }
        }
      }
      ops.add(
        PushOp(
          opId: entry.opId,
          op: OpType.values.byName(entry.op),
          recordId: entry.recordId,
          type: type,
          fields: fields,
          baseRev: baseRev,
        ),
      );
    }
    return (ops, converged);
  }

  /// Writes server truth onto the local row and records the payload as
  /// the diff base for this record's future pushes.
  ///
  /// [acknowledged] maps record ids the server just accepted in this round to
  /// their rev; a duplicate fold uses it to tombstone obsolete child ids that
  /// reached the server before the fold (their snapshot was never written).
  Future<void> _applyRemote(
    SyncRecord record,
    RecordScope tx, {
    Map<String, int>? acknowledged,
  }) async {
    if (_stopped) throw const _SyncStopped();
    final applied = await _applier.applyDetailed(record, tx);
    if (applied == null) return;
    if (_stopped) throw const _SyncStopped();
    if (record.deleted) {
      await snapshots.remove(record.id);
      return;
    }
    await snapshots.write(
      record.id,
      SyncSnapshot(rev: record.rev, payload: record.payload),
    );
    await _backfillLegacyEventTimezone(record);
    final duplicate = applied.duplicate;
    if (duplicate != null &&
        (record.type == RecordType.event || record.type == RecordType.todo)) {
      // S-10: the canonical record just landed on a row that used to carry a
      // different syncId (or beside a duplicate that carried it). Move the
      // duplicate's children onto the canonical identity, queue them, and
      // forget the duplicate's snapshots and outbox ops.
      final obsolete = await completeDuplicateFold(
        db,
        tx,
        type: record.type,
        fold: duplicate,
        canonicalSyncId: record.id,
      );
      for (final entry in obsolete.entries) {
        final snapshot = await snapshots.read(entry.key);
        final rev = snapshot?.rev ?? acknowledged?[entry.key];
        if (rev != null) {
          // The old identity was already acknowledged by the server (e.g. a
          // tag link pushed in the same round as the duplicate parent):
          // tombstone it so no orphan row stays behind.
          await SyncOutbox.enqueueDeletes(db, [
            OutboxTarget(
              type: entry.value,
              recordId: entry.key,
              baseRev: rev,
            ),
          ]);
        }
        await snapshots.remove(entry.key);
      }
    }
  }

  /// A recurring event arriving without a usable `payload.timezone` (created
  /// by an old client or an MCP call that omitted it) would be expanded in
  /// UTC on the server. Queue a local upsert so the dirty-field diff sends
  /// only the missing zone; the next round settles it and the converged op
  /// is dropped if another device already fixed the record.
  Future<void> _backfillLegacyEventTimezone(SyncRecord record) async {
    if (record.type != RecordType.event) return;
    final rrule = record.payload['rrule'];
    if (rrule is! String || rrule.trim().isEmpty) return;
    if (isValidIanaTimeZone(record.payload['timezone'])) return;
    if (!isValidIanaTimeZone(localTimeZoneName())) return;
    final row = await (db.select(
      db.events,
    )..where((t) => t.syncId.equals(record.id))).getSingleOrNull();
    if (row == null || row.deletedAt != null) return;
    await SyncOutbox.enqueueUpsert(db, RecordType.event, row.id);
  }

  Future<int?> _liveServerRev(RecordType type, String recordId) async {
    if (type == RecordType.event) {
      final row = await (db.select(
        db.events,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.taskAllocation) {
      final row = await (db.select(
        db.taskAllocations,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.taskInstanceState) {
      final row = await (db.select(
        db.taskInstanceStates,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.agentRun) {
      final row = await (db.select(
        db.agentRuns,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.reminder) {
      final row = await (db.select(
        db.reminders,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.tag) {
      final row = await (db.select(
        db.tags,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.attachment) {
      final row = await (db.select(
        db.attachments,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    if (type == RecordType.space) {
      final row = await (db.select(
        db.spaces,
      )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
      return row?.serverRev;
    }
    final row = await (db.select(
      db.todos,
    )..where((t) => t.syncId.equals(recordId))).getSingleOrNull();
    return row?.serverRev;
  }

  Future<void> _dropOps(List<String> opIds) async {
    if (opIds.isEmpty) return;
    await (db.delete(db.syncOutbox)..where((t) => t.opId.isIn(opIds))).go();
  }

  // 身份回填只改 syncId，参考时间与父状态都没变 → 有意空登记（空批被 publish
  // 丢弃，不发事件）。仍经 RecordScope 开事务：SPEC §3.5 规则 1 的口径是"一切
  // events/todos 行写入都在缝里"，与要不要发事件是两回事。
  /// Queues every calendar the server has never acknowledged. Runs once when
  /// the server first advertises calendar support (and again only if a later
  /// round finds a row that still has rev 0 — e.g. an offline-created one).
  Future<void> _calendarEntitySweep() => RecordScope.run(db, (_) async {
    final calendars = await (db.select(
      db.calendars,
    )..where((t) => t.serverRev.equals(0))).get();
    for (final row in calendars) {
      await SyncOutbox.enqueueUpsert(db, RecordType.calendar, row.id);
    }
  });

  /// Queues a backfill upsert for every recurring event whose last-known
  /// server payload lacks a usable `timezone`. Only records with a snapshot
  /// are touched: a row never synced to this server keeps its identity rules
  /// (no re-upload after an identity switch) and gets the zone on its own
  /// first push.
  Future<void> _eventTimezoneBackfillSweep() => RecordScope.run(db, (_) async {
    final events = await (db.select(
      db.events,
    )..where((t) => t.deletedAt.isNull() & t.rrule.isNotNull())).get();
    for (final row in events) {
      final rrule = row.rrule;
      final syncId = row.syncId;
      if (rrule == null || rrule.trim().isEmpty) continue;
      if (syncId == null || syncId.isEmpty) continue;
      final snapshot = await snapshots.read(syncId);
      if (snapshot == null) continue;
      if (isValidIanaTimeZone(snapshot.payload['timezone'])) continue;
      await SyncOutbox.enqueueUpsert(db, RecordType.event, row.id);
    }
  });

  Future<void> _baselineSweep() => RecordScope.run(db, (_) async {
    // Calendars first: building an event/todo payload below links its
    // calendar's sync identity, so a NULL-syncId scan afterwards would miss
    // the calendar that is about to be referenced.
    final calendars = await (db.select(
      db.calendars,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in calendars) {
      await SyncOutbox.enqueueUpsert(db, RecordType.calendar, row.id);
    }
    final events = await (db.select(
      db.events,
    )..where((t) => t.syncId.isNull() & t.deletedAt.isNull())).get();
    for (final row in events) {
      await SyncOutbox.enqueueUpsert(db, RecordType.event, row.id);
    }
    final todos = await (db.select(
      db.todos,
    )..where((t) => t.syncId.isNull() & t.deletedAt.isNull())).get();
    for (final row in todos) {
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, row.id);
    }
    final tags = await (db.select(
      db.tags,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in tags) {
      await SyncOutbox.enqueueUpsert(db, RecordType.tag, row.id);
    }
    final allocations = await (db.select(
      db.taskAllocations,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in allocations) {
      await SyncOutbox.enqueueUpsert(db, RecordType.taskAllocation, row.id);
    }
    final spaces = await (db.select(
      db.spaces,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in spaces) {
      if (isBuiltInSpaceSlug(row.slug)) continue;
      await SyncOutbox.enqueueUpsert(db, RecordType.space, row.id);
    }
    await _baselineTagAssociations();
    await _baselineReminders();
    await _baselineAttachments();
  });

  /// S-10: tag links created before sync existed (or imported) reach the
  /// server with the parent and tag identities resolved above.
  Future<void> _baselineTagAssociations() async {
    final eventLinks = await (db.select(
      db.eventTags,
    )..where((t) => t.syncId.isNull())).get();
    for (final link in eventLinks) {
      final parent = await (db.select(
        db.events,
      )..where((t) => t.id.equals(link.eventId))).getSingleOrNull();
      if (parent == null || parent.deletedAt != null || parent.syncId == null) {
        continue;
      }
      await SyncOutbox.enqueueTagAssociationUpsert(
        db,
        parentType: 'event',
        parentId: link.eventId,
        tagId: link.tagId,
      );
    }
    final todoLinks = await (db.select(
      db.todoTags,
    )..where((t) => t.syncId.isNull())).get();
    for (final link in todoLinks) {
      final parent = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(link.todoId))).getSingleOrNull();
      if (parent == null || parent.deletedAt != null || parent.syncId == null) {
        continue;
      }
      await SyncOutbox.enqueueTagAssociationUpsert(
        db,
        parentType: 'todo',
        parentId: link.todoId,
        tagId: link.tagId,
      );
    }
  }

  /// S-10: reminders of rows that predate sync. A reminder whose parent is
  /// gone or is a deleted row that never synced has nothing to attach to.
  Future<void> _baselineReminders() async {
    final reminders = await (db.select(
      db.reminders,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in reminders) {
      if (!await _parentCanSync(row.parentType, row.parentId)) continue;
      await SyncOutbox.enqueueUpsert(db, RecordType.reminder, row.id);
    }
  }

  /// S-10: attachment metadata of rows that predate sync.
  Future<void> _baselineAttachments() async {
    final attachments = await (db.select(
      db.attachments,
    )..where((t) => t.syncId.isNull())).get();
    for (final row in attachments) {
      if (!await _parentCanSync(row.parentType, row.parentId)) continue;
      await SyncOutbox.enqueueUpsert(db, RecordType.attachment, row.id);
    }
  }

  Future<bool> _parentCanSync(String parentType, int parentId) async {
    if (parentType == 'event') {
      final parent = await (db.select(
        db.events,
      )..where((t) => t.id.equals(parentId))).getSingleOrNull();
      return parent != null &&
          parent.deletedAt == null &&
          parent.syncId != null &&
          parent.syncId!.isNotEmpty;
    }
    if (parentType == 'todo') {
      final parent = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(parentId))).getSingleOrNull();
      return parent != null &&
          parent.deletedAt == null &&
          parent.syncId != null &&
          parent.syncId!.isNotEmpty;
    }
    return false;
  }

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(_backoff.nextDuration(), () {
      if (!_stopped) unawaited(requestRound());
    });
  }

  void _emit(SyncStatus next) {
    _status = next;
    if (!_statusController.isClosed) _statusController.add(next);
  }
}

const _reminderTagAttachmentTypes = {
  RecordType.reminder,
  RecordType.tag,
  RecordType.tagAssociation,
  RecordType.attachment,
};

class _SyncStopped implements Exception {
  const _SyncStopped();
}
