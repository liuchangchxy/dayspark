import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;

import '../data/record_writer.dart';
import '../db.dart';
import '../http.dart';

/// Default grace period before an unreferenced blob on disk becomes eligible
/// for orphan garbage collection. Protects in-flight uploads whose metadata
/// `attachment` sync record has not yet been pushed.
const Duration defaultAttachmentOrphanGracePeriod = Duration(hours: 1);

/// Default interval between background orphan-blob sweeps when `serve()` runs.
const Duration defaultAttachmentOrphanSweepInterval = Duration(hours: 6);

/// Extracts a non-empty `serverFileRef` string from an attachment payload map.
String? extractAttachmentFileRef(Map<String, dynamic> payload) {
  final value = payload['serverFileRef'];
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}

/// Summary returned by an orphan-blob garbage collection sweep.
final class AttachmentGcResult {
  const AttachmentGcResult({
    this.deletedFiles = 0,
    this.reclaimedBytes = 0,
  });

  final int deletedFiles;
  final int reclaimedBytes;

  AttachmentGcResult operator +(AttachmentGcResult other) => AttachmentGcResult(
    deletedFiles: deletedFiles + other.deletedFiles,
    reclaimedBytes: reclaimedBytes + other.reclaimedBytes,
  );
}

/// Owns per-user attachment blob storage, quota enforcement, explicit deletion,
/// post-sync-push release, and grace-period-guarded orphan garbage collection.
///
/// All mutating blob operations for a given user serialize on a per-user mutex
/// so quota checks, uploads, deletes, and sweeps cannot race each other.
class AttachmentStore {
  AttachmentStore({
    required this.db,
    required String storageDir,
    this.maxUserBytes = defaultMaxUserAttachmentBytes,
    this.orphanGracePeriod = defaultAttachmentOrphanGracePeriod,
    DateTime Function()? clock,
  }) : rootDir = Directory(storageDir),
       _clock = clock ?? DateTime.now {
    if (!rootDir.existsSync()) {
      rootDir.createSync(recursive: true);
    }
  }

  final AppDatabase db;
  final Directory rootDir;
  final int maxUserBytes;
  final Duration orphanGracePeriod;
  final DateTime Function() _clock;
  final _PerUserMutex _locks = _PerUserMutex();

  /// Runs [action] while holding the per-user attachment mutex for [userId].
  ///
  /// Callers that mutate `attachment` records in the database and then release
  /// blobs should wrap both steps in this lock (and call
  /// [releaseUnreferencedLocked] inside [action]) so record writes cannot
  /// interleave between an active-reference query and blob deletion.
  Future<T> withUserLock<T>(String userId, Future<T> Function() action) =>
      _locks.run(userId, action);

  /// Stores [bytes] under [userId]'s namespace and returns its opaque ref.
  ///
  /// When the upload would exceed [maxUserBytes], performs one per-user orphan
  /// sweep (still honoring [orphanGracePeriod]) before rejecting with 413 so
  /// stale orphan blobs cannot permanently lock out the account.
  Future<String> saveUpload(String userId, List<int> bytes) async {
    final userDir = _userDir(userId);
    return _locks.run(userId, () async {
      var usedBytes = _userStorageBytes(userDir);
      if (usedBytes + bytes.length > maxUserBytes &&
          bytes.length <= maxUserBytes) {
        await _sweepUserOrphansLocked(userId, userDir);
        usedBytes = _userStorageBytes(userDir);
      }
      if (usedBytes + bytes.length > maxUserBytes) {
        throw ApiException(
          413,
          errValidation,
          'attachment storage quota exceeded ($usedBytes/$maxUserBytes bytes used)',
        );
      }
      await userDir.create(recursive: true);
      final ref = newOpId();
      final tempFile = File(p.join(userDir.path, '$ref.tmp'));
      final file = File(p.join(userDir.path, ref));
      try {
        await tempFile.writeAsBytes(bytes, flush: true);
        await tempFile.rename(file.path);
      } catch (_) {
        if (tempFile.existsSync()) {
          await tempFile.delete();
        }
        rethrow;
      }
      return ref;
    });
  }

  /// Resolves [ref] inside [userId]'s namespace with traversal validation.
  File resolveBlob(String userId, String? ref) {
    if (ref == null || ref.isEmpty) {
      throw ApiException(400, errValidation, 'file ref required');
    }
    return File(p.join(_userDir(userId).path, _plainSegment(ref, 'file ref')));
  }

  /// Idempotently deletes [ref] inside [userId]'s namespace.
  Future<void> deleteBlob(String userId, String? ref) async {
    final file = resolveBlob(userId, ref);
    await _locks.run(userId, () async {
      if (file.existsSync()) {
        await file.delete();
      }
    });
  }

  /// Best-effort deletion of [candidateRefs] released by applied sync writes
  /// (e.g. `attachment` record deletion or `serverFileRef` replacement) when
  /// they are no longer referenced by any active `attachment` record for
  /// [userId]. Safe to call immediately without waiting for [orphanGracePeriod]
  /// because the server observed an explicit ownership release.
  Future<AttachmentGcResult> releaseUnreferenced(
    String userId,
    Iterable<String> candidateRefs,
  ) async {
    final candidates = candidateRefs.where(_isPlainSegment).toSet();
    if (candidates.isEmpty) {
      return const AttachmentGcResult();
    }
    return _locks.run(
      userId,
      () => _releaseUnreferencedLocked(userId, candidates),
    );
  }

  /// Like [releaseUnreferenced], but requires the caller to already hold
  /// [withUserLock] for [userId]. Avoids re-entrant deadlock when a sync push
  /// batch writes `attachment` records and releases unreferenced blobs inside
  /// the same critical section.
  Future<AttachmentGcResult> releaseUnreferencedLocked(
    String userId,
    Iterable<String> candidateRefs,
  ) async {
    final candidates = candidateRefs.where(_isPlainSegment).toSet();
    if (candidates.isEmpty) {
      return const AttachmentGcResult();
    }
    return _releaseUnreferencedLocked(userId, candidates);
  }

  Future<AttachmentGcResult> _releaseUnreferencedLocked(
    String userId,
    Set<String> candidates,
  ) async {
    final userDir = _userDir(userId);
    if (!userDir.existsSync()) {
      return const AttachmentGcResult();
    }
    final activeRefs = await _activeAttachmentRefs(userId);
    var deletedFiles = 0;
    var reclaimedBytes = 0;
    for (final ref in candidates) {
      if (activeRefs.contains(ref)) {
        continue;
      }
      final file = File(p.join(userDir.path, ref));
      final deleted = await _tryDeleteRegularFile(file);
      if (deleted != null) {
        deletedFiles++;
        reclaimedBytes += deleted;
      }
    }
    return AttachmentGcResult(
      deletedFiles: deletedFiles,
      reclaimedBytes: reclaimedBytes,
    );
  }

  /// Sweeps expired orphan blobs (and stale `.tmp` staging files) inside
  /// [userId]'s namespace. Blobs newer than [orphanGracePeriod] or still
  /// referenced by any non-deleted `attachment` record are preserved.
  Future<AttachmentGcResult> sweepUserOrphans(String userId) {
    final userDir = _userDir(userId);
    return _locks.run(userId, () => _sweepUserOrphansLocked(userId, userDir));
  }

  /// Sweeps expired orphan blobs across every user namespace directory on disk.
  Future<AttachmentGcResult> sweepAllUsers() async {
    if (!rootDir.existsSync()) {
      return const AttachmentGcResult();
    }
    var total = const AttachmentGcResult();
    for (final entity in rootDir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final userId = p.basename(entity.path);
      if (!_isPlainSegment(userId)) continue;
      total += await sweepUserOrphans(userId);
    }
    return total;
  }

  Future<AttachmentGcResult> _sweepUserOrphansLocked(
    String userId,
    Directory userDir,
  ) async {
    if (!userDir.existsSync()) {
      return const AttachmentGcResult();
    }
    final cutoff = _clock().toUtc().subtract(orphanGracePeriod);
    final staleBlobs = <File>[];
    final staleTemps = <File>[];
    for (final entity in userDir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!_isPlainSegment(name)) continue;
      final FileStat stat;
      try {
        stat = entity.statSync();
      } on FileSystemException {
        continue;
      }
      if (stat.type != FileSystemEntityType.file) continue;
      if (orphanGracePeriod > Duration.zero &&
          stat.modified.toUtc().isAfter(cutoff)) {
        continue;
      }
      if (name.endsWith('.tmp')) {
        staleTemps.add(entity);
      } else {
        staleBlobs.add(entity);
      }
    }
    if (staleBlobs.isEmpty && staleTemps.isEmpty) {
      return const AttachmentGcResult();
    }
    final activeRefs = staleBlobs.isEmpty
        ? const <String>{}
        : await _activeAttachmentRefs(userId);
    var deletedFiles = 0;
    var reclaimedBytes = 0;
    for (final file in staleTemps) {
      final deleted = await _tryDeleteRegularFile(file);
      if (deleted != null) {
        deletedFiles++;
        reclaimedBytes += deleted;
      }
    }
    for (final file in staleBlobs) {
      final ref = p.basename(file.path);
      if (activeRefs.contains(ref)) {
        continue;
      }
      final deleted = await _tryDeleteRegularFile(file);
      if (deleted != null) {
        deletedFiles++;
        reclaimedBytes += deleted;
      }
    }
    return AttachmentGcResult(
      deletedFiles: deletedFiles,
      reclaimedBytes: reclaimedBytes,
    );
  }

  Future<Set<String>> _activeAttachmentRefs(String userId) async {
    final rows = await db
        .customSelect(
          'SELECT payload_json FROM records '
          "WHERE user_id = ? AND type = 'attachment' AND deleted = 0",
          variables: [Variable.withString(userId)],
          readsFrom: {db.records},
        )
        .get();
    final refs = <String>{};
    for (final row in rows) {
      try {
        final decoded = jsonDecode(row.read<String>('payload_json'));
        if (decoded is Map<String, dynamic>) {
          final ref = extractAttachmentFileRef(decoded);
          if (ref != null) {
            refs.add(ref);
          }
        }
      } on FormatException {
        // Ignore malformed historical payloads so GC never stalls.
      }
    }
    return refs;
  }

  /// Blobs live under their owner's directory, so a ref only resolves inside
  /// the caller's namespace: another account holding the same opaque token
  /// finds nothing there (404 on download, no-op on delete).
  Directory _userDir(String userId) =>
      Directory(p.join(rootDir.path, _plainSegment(userId, 'user scope')));
}

Future<int?> _tryDeleteRegularFile(File file) async {
  try {
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type != FileSystemEntityType.file) {
      return null;
    }
    final size = file.lengthSync();
    await file.delete();
    return size;
  } on FileSystemException {
    return null;
  }
}

int _userStorageBytes(Directory userDir) {
  if (!userDir.existsSync()) return 0;
  var total = 0;
  for (final entity in userDir.listSync(followLinks: false)) {
    if (entity is File) {
      total += entity.lengthSync();
    }
  }
  return total;
}

bool _isPlainSegment(String value) =>
    value.isNotEmpty &&
    value != '.' &&
    value != '..' &&
    value == p.basename(value) &&
    !value.contains('%') &&
    !value.contains('\\');

/// Refs are opaque ids the server issued, so anything that is not a plain
/// file-name token — a path separator, a dot segment, or a percent-encoded
/// form of either (shelf_router does not decode `%2F`, so `..%2Fsecret`
/// would otherwise be looked up as a literal name) — is a traversal
/// attempt rather than a ref. The user id gets the same rule; it is signed
/// by us, but a filesystem path should never depend on that.
String _plainSegment(String value, String field) {
  if (!_isPlainSegment(value)) {
    throw ApiException(400, errValidation, 'invalid $field');
  }
  return value;
}

/// Serializes quota check + write, delete, release, and sweep operations per
/// user so concurrent operations for the same account never race.
class _PerUserMutex {
  final Map<String, Future<void>> _tails = {};

  Future<T> run<T>(String userId, Future<T> Function() action) async {
    final previous = _tails[userId];
    final completer = Completer<void>();
    final current = completer.future;
    _tails[userId] = current;
    try {
      if (previous != null) {
        await previous;
      }
      return await action();
    } finally {
      if (identical(_tails[userId], current)) {
        _tails.remove(userId);
      }
      completer.complete();
    }
  }
}
