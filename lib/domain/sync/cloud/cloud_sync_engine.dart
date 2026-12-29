import 'dart:async';
import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide Column;
import 'package:flutter/foundation.dart';

import '../exponential_backoff.dart';
import '../sync_applier.dart';
import '../sync_config.dart';
import '../sync_engine.dart' show SyncFailure, SyncPhase, SyncStatus;
import '../sync_outbox.dart';
import '../sync_payload.dart';
import 'cloud_state_cipher.dart';
import 'cloud_sync_backend.dart';
import 'cloud_sync_settings.dart';
import 'cloud_sync_state.dart';

/// The provider-neutral half of cloud-drive sync: one document, read →
/// (decrypt) → merge → (encrypt) → conditional write → apply. Every provider
/// contributes only a [CloudSyncBackend]; none of them gets its own algorithm.
///
/// Differences from [SyncEngine] (the self-hosted transport), and why:
/// - There is no server clock, so the merge timestamp is this device's clock
///   pushed past the document's own `mergedAt` (see [nextCloudWriteTime]).
/// - There is no server to assign op verdicts, so the merge runs locally and
///   the conditional write is what turns a lost race into a retry instead of
///   a silent overwrite.
/// - There is no cursor: the document is a full snapshot, so "pull" is
///   "apply every record whose rev differs from the last one we applied".
class CloudSyncEngine {
  CloudSyncEngine({
    required this.db,
    required this.backend,
    required this.snapshots,
    required this.stateStore,
    CloudStateCipher? cipher,
    SyncApplier? applier,
    DateTime Function()? clock,
  }) : _cipher = cipher,
       _applier = applier ?? SyncApplier(db),
       _clock = clock ?? DateTime.now {
    _statusController = StreamController<SyncStatus>.broadcast(
      onListen: () => _statusController.add(_status),
    );
  }

  /// A conditional write that keeps losing means the peer is writing faster
  /// than we can merge; give up this round and let the retry timer re-run it
  /// instead of spinning.
  static const int maxMergeRetries = 3;

  final AppDatabase db;
  final CloudSyncBackend backend;
  final SyncSnapshotStore snapshots;
  final CloudSyncStateStore stateStore;
  final CloudStateCipher? _cipher;
  final SyncApplier _applier;
  final DateTime Function() _clock;

  SyncStatus _status = const SyncStatus();
  late final StreamController<SyncStatus> _statusController;
  StreamSubscription? _outboxSub;
  Timer? _kickTimer;
  Timer? _retryTimer;
  bool _started = false;
  bool _stopped = false;
  bool _roundRunning = false;
  bool _roundQueued = false;
  Completer<bool>? _activeRound;
  final ExponentialBackoff _backoff = ExponentialBackoff(
    initialSeconds: 1,
    maxSeconds: 60,
  );

  SyncStatus get status => _status;
  Stream<SyncStatus> get statusStream => _statusController.stream;
  bool get isRunning => _started && !_stopped;

  Future<void> start() async {
    if (_started || _stopped) return;
    _started = true;
    _outboxSub = db
        .tableUpdates(TableUpdateQuery.onTable(db.syncOutbox))
        .listen((_) => _onOutboxEvent());
    await requestRound();
  }

  Future<void> stop() async {
    _stopped = true;
    _kickTimer?.cancel();
    _retryTimer?.cancel();
    await _outboxSub?.cancel();
    if (!_statusController.isClosed) await _statusController.close();
  }

  /// Manual "sync now": one round, awaited, no retry timer involvement.
  /// If a round is already running, awaits that in-flight round and returns
  /// its actual outcome instead of reporting a synthetic success.
  Future<bool> syncNow() async {
    if (_stopped) return false;
    if (_roundRunning) {
      final inFlight = _activeRound?.future;
      if (inFlight == null) return false;
      return await inFlight;
    }
    return _runRoundLoop();
  }

  Future<void> requestRound() async {
    if (!_started || _stopped) return;
    if (_roundRunning) {
      _roundQueued = true;
      return;
    }
    await _runRoundLoop();
  }

  Future<bool> _runRoundLoop() async {
    final completer = Completer<bool>();
    _activeRound = completer;
    _roundRunning = true;
    var lastOk = false;
    try {
      do {
        _roundQueued = false;
        lastOk = await _runRound();
        if (!lastOk || _stopped) break;
      } while (_roundQueued && !_stopped);
      return _stopped ? false : lastOk;
    } finally {
      _roundRunning = false;
      _activeRound = null;
      if (!completer.isCompleted) {
        completer.complete(_stopped ? false : lastOk);
      }
    }
  }

  void _onOutboxEvent() {
    _kickTimer?.cancel();
    _kickTimer = Timer(const Duration(milliseconds: 50), () async {
      if (_stopped || !_started) return;
      final pending = await (db.select(db.syncOutbox)).get();
      if (_stopped || !_started) return;
      if (pending.isNotEmpty) await requestRound();
    });
  }

  Future<bool> _runRound() async {
    if (_stopped) return false;
    final startedAt = _clock();
    try {
      _emit(
        SyncStatus(phase: SyncPhase.pushing, lastSyncAt: _status.lastSyncAt),
      );

      // Read and validate the remote document before running a baseline sweep
      // so an unprovisioned device facing an encrypted, unreadable, or
      // unreachable remote fails cleanly without mutating the local outbox.
      var file = await backend.read();
      if (_stopped) return false;
      var remoteWasEncrypted = false;
      var remote = CloudSyncState.empty();
      if (file != null) {
        final (state, wasEncrypted) = _decodeRemote(file.body);
        remote = state;
        remoteWasEncrypted = wasEncrypted;
      }

      if (!await stateStore.isProvisioned()) {
        if (_stopped) return false;
        await _baselineSweep();
        if (_stopped) return false;
      }

      final entries = await (db.select(
        db.syncOutbox,
      )..orderBy([(t) => OrderingTerm.asc(t.createdAt)])).get();
      if (_stopped) return false;
      final converged = <String>[];
      final ops = await _buildOps(entries, converged);
      if (_stopped) return false;
      if (converged.isNotEmpty) await _dropOps(converged);
      if (_stopped) return false;

      var directoryReady = false;
      for (var attempt = 0; ; attempt++) {
        if (_stopped) return false;
        if (attempt > 0) {
          file = await backend.read();
          if (_stopped) return false;
          remoteWasEncrypted = false;
          if (file == null) {
            remote = CloudSyncState.empty();
          } else {
            final (state, wasEncrypted) = _decodeRemote(file.body);
            remote = state;
            remoteWasEncrypted = wasEncrypted;
          }
        }
        final outcome = mergeCloudOps(state: remote, ops: ops, now: _clock());
        if (file == null && !directoryReady) {
          await backend.ensureReady();
          if (_stopped) return false;
          directoryReady = true;
        }
        final needsEncryptUpgrade = _cipher != null && !remoteWasEncrypted;
        if (ops.isEmpty && file != null && !needsEncryptUpgrade) {
          // Nothing local to send: the document is the truth, so apply only
          // what this device has not applied yet. Writing an identical body
          // would bump the validator and make the peer re-read for nothing.
          final committed = await _commit(
            ops: ops,
            outcome: outcome,
            etag: file.etag,
            at: startedAt,
          );
          if (!committed || _stopped) return false;
          _retryTimer?.cancel();
          _backoff.reset();
          _emit(
            SyncStatus(
              phase: SyncPhase.idle,
              lastSyncAt: startedAt,
              lastRejected: _status.lastRejected,
            ),
          );
          return true;
        }
        try {
          if (_stopped) return false;
          final encoded = jsonEncode(outcome.state.toJson());
          final body = _cipher == null ? encoded : _cipher.encrypt(encoded);
          final etag = await backend.write(
            body: body,
            ifMatch: file?.etag,
          );
          if (_stopped) return false;
          final committed = await _commit(
            ops: ops,
            outcome: outcome,
            etag: etag,
            at: startedAt,
          );
          if (!committed || _stopped) return false;
          _retryTimer?.cancel();
          _backoff.reset();
          _emit(
            SyncStatus(
              phase: SyncPhase.idle,
              lastSyncAt: startedAt,
              lastRejected: outcome.conflictedOpIds.isEmpty
                  ? _status.lastRejected
                  : const ['conflict'],
            ),
          );
          return true;
        } on CloudPreconditionFailed {
          if (_stopped) return false;
          if (attempt + 1 >= maxMergeRetries) rethrow;
          _emit(
            SyncStatus(
              phase: SyncPhase.pushing,
              lastSyncAt: _status.lastSyncAt,
            ),
          );
        }
      }
    } on _CloudSyncStopped {
      return false;
    } catch (e) {
      if (_stopped) return false;
      debugPrint('cloud sync: round failed: $e');
      final failure = _classifyFailure(e);
      _emit(
        SyncStatus(
          phase: SyncPhase.error,
          lastError: '$e',
          lastFailure: failure,
          lastSyncAt: _status.lastSyncAt,
          lastRejected: _status.lastRejected,
        ),
      );
      if (e is! CloudDecryptionException && failure != SyncFailure.authRequired) {
        _scheduleRetry();
      }
      return false;
    }
  }

  (CloudSyncState, bool) _decodeRemote(String body) {
    final encrypted = CloudStateCipher.isEncryptedDocument(body);
    final String plaintext;
    if (encrypted) {
      final cipher = _cipher;
      if (cipher == null) {
        throw const CloudDecryptionException(
          'Remote document is encrypted. Enter your sync passphrase to unlock it.',
        );
      }
      plaintext = cipher.decrypt(body);
    } else {
      plaintext = body;
    }
    final decoded = jsonDecode(plaintext);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('cloud state document must be a JSON object');
    }
    return (CloudSyncState.fromJson(decoded), encrypted);
  }

  SyncFailure _classifyFailure(Object error) {
    if (error is CloudBackendException) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        return SyncFailure.authRequired;
      }
      return SyncFailure.other;
    }
    if (error is DioException) {
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout) {
        return SyncFailure.offline;
      }
    }
    return SyncFailure.other;
  }

  Future<bool> _commit({
    required List<CloudOp> ops,
    required CloudMergeOutcome outcome,
    required String etag,
    required DateTime at,
  }) async {
    if (_stopped) return false;
    final recordIdByOp = {for (final op in ops) op.opId: op.recordId};
    final conflicted = <String>{
      for (final result in outcome.results)
        if (result.status == CloudOpStatus.conflict)
          if (recordIdByOp[result.opId] != null) recordIdByOp[result.opId]!,
    };
    final snapshotOps = <({String id, SyncSnapshot? snapshot})>[];
    await RecordScope.run(db, (tx) async {
      for (final entry in outcome.state.records.values) {
        if (_stopped) throw const _CloudSyncStopped();
        final record = entry.record;
        final snapshot = await snapshots.read(record.id);
        final forced = conflicted.contains(record.id);
        if (!forced && snapshot != null && snapshot.rev == record.rev) {
          continue;
        }
        if (_stopped) throw const _CloudSyncStopped();
        final applied = await _applier.apply(record, tx);
        if (_stopped) throw const _CloudSyncStopped();
        if (record.deleted) {
          snapshotOps.add((id: record.id, snapshot: null));
        } else if (applied || forced) {
          snapshotOps.add((
            id: record.id,
            snapshot: SyncSnapshot(rev: record.rev, payload: record.payload),
          ));
        }
      }
      if (_stopped) throw const _CloudSyncStopped();
      await _dropOps([for (final result in outcome.results) result.opId]);
    });
    if (_stopped) return false;
    // SharedPreferences is outside SQLite's transaction, so only persist
    // snapshot changes after RecordScope.run commits and we are still active.
    for (final op in snapshotOps) {
      if (_stopped) return false;
      final snapshot = op.snapshot;
      if (snapshot == null) {
        await snapshots.remove(op.id);
      } else {
        await snapshots.write(op.id, snapshot);
      }
    }
    if (_stopped) return false;
    await stateStore.writeEtag(etag);
    if (_stopped) return false;
    if (!await stateStore.isProvisioned()) {
      if (_stopped) return false;
      await stateStore.markProvisioned();
    }
    if (_stopped) return false;
    await stateStore.writeLastSyncAt(at);
    return true;
  }

  Future<List<CloudOp>> _buildOps(
    List<SyncOutboxEntry> entries,
    List<String> converged,
  ) async {
    final ops = <CloudOp>[];
    for (final entry in entries) {
      final type = recordTypeFromJson(entry.type, 'outbox type');
      final rawFields = entry.payloadJson == null
          ? null
          : jsonDecode(entry.payloadJson!) as Map<String, dynamic>;
      var fields = rawFields;
      if (entry.op == OpType.upsert.name) {
        final snapshot = await snapshots.read(entry.recordId);
        // taskInstanceState is a whole small state (status/completedAt/
        // updatedAt) arbitrated by updatedAt, not a field union — diffing it
        // against the snapshot could drop the very field that wins.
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
      }
      ops.add(
        CloudOp(
          opId: entry.opId,
          recordId: entry.recordId,
          type: type,
          op: OpType.values.byName(entry.op),
          fields: fields,
          baseRev: entry.baseRev ?? 0,
          clientTs: _extractOpClientTs(entry, rawFields),
        ),
      );
    }
    return ops;
  }

  /// Extracts the latest edit timestamp for tombstone/stale-delete guards.
  ///
  /// `SyncOutbox.createdAt` intentionally keeps the oldest timestamp so the
  /// queue stays ordered, whereas `entry.opId` is a fresh UUIDv7 minted on
  /// every enqueue/collapse and `payload['updatedAt']` reflects the record's
  /// latest write time.
  DateTime _extractOpClientTs(
    SyncOutboxEntry entry,
    Map<String, dynamic>? rawFields,
  ) {
    final opIdTs = _uuidV7Timestamp(entry.opId);
    final updatedAt = rawFields == null
        ? null
        : parseIso(rawFields['updatedAt']);
    if (opIdTs != null && updatedAt != null) {
      return updatedAt.isAfter(opIdTs) ? updatedAt : opIdTs;
    }
    return opIdTs ?? updatedAt ?? entry.createdAt.toUtc();
  }

  DateTime? _uuidV7Timestamp(String id) {
    if (id.length != 36 ||
        id[8] != '-' ||
        id[13] != '-' ||
        id[14] != '7' ||
        id[18] != '-' ||
        id[23] != '-') {
      return null;
    }
    final hex = id.substring(0, 8) + id.substring(9, 13);
    final ms = int.tryParse(hex, radix: 16);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// Gives every local row an op so the destination receives the full
  /// dataset on first configure and after a source switch.
  ///
  /// The shared snapshot sweep also resets `serverRev`: a cloud transport
  /// never assigned one, and a later switch to the self-hosted server would
  /// otherwise push a base revision the new server has never seen.
  Future<void> _baselineSweep() => SyncOutbox.enqueueFullSnapshot(db);

  Future<void> _dropOps(List<String> opIds) async {
    if (opIds.isEmpty) return;
    await (db.delete(db.syncOutbox)..where((t) => t.opId.isIn(opIds))).go();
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

class _CloudSyncStopped implements Exception {
  const _CloudSyncStopped();
}
