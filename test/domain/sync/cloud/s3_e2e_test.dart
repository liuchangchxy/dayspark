import 'dart:convert';
import 'dart:io';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_engine.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/s3_backend.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync_test_support.dart';
import 'cloud_test_support.dart';

/// File-backed local S3-compatible HTTP server verifying SigV4 header presence
/// and enforcing ETag / If-Match / If-None-Match (412 on mismatch).
class _LocalS3Server {
  _LocalS3Server(this.server, this.rootDir, this.bucket);

  final HttpServer server;
  final Directory rootDir;
  final String bucket;
  int _rev = 0;
  final Map<String, String> _etags = {};
  bool forceNextPut412 = false;

  String get endpoint => 'http://127.0.0.1:${server.port}';

  static Future<_LocalS3Server> start({
    required Directory rootDir,
    String bucket = 'dayspark-e2e',
  }) async {
    await Directory('${rootDir.path}${Platform.pathSeparator}$bucket').create(
      recursive: true,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final s3 = _LocalS3Server(server, rootDir, bucket);
    server.listen(s3._handle);
    return s3;
  }

  Future<void> close() => server.close(force: true);

  File _fileFor(String urlPath) {
    final safe = urlPath
        .replaceAll(RegExp(r'^/+'), '')
        .replaceAll('/', Platform.pathSeparator);
    return File('${rootDir.path}${Platform.pathSeparator}$safe');
  }

  Future<void> _handle(HttpRequest request) async {
    final res = request.response;
    final auth = request.headers.value('authorization') ?? '';
    if (!auth.startsWith('AWS4-HMAC-SHA256 ')) {
      res.statusCode = 403;
      await res.close();
      return;
    }

    final path = request.uri.path;
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty || segments.first != bucket) {
      res.statusCode = 404;
      res.write('<Error><Code>NoSuchBucket</Code></Error>');
      await res.close();
      return;
    }

    if (segments.length == 1 && request.method == 'HEAD') {
      res.statusCode = 200;
      await res.close();
      return;
    }

    final file = _fileFor(path);
    switch (request.method) {
      case 'GET':
        if (!await file.exists()) {
          res.statusCode = 404;
          res.write('<Error><Code>NoSuchKey</Code></Error>');
        } else {
          res.statusCode = 200;
          res.headers.set('etag', _etags[path] ?? '"v0"');
          res.write(await file.readAsString());
        }
      case 'HEAD':
        if (!await file.exists()) {
          res.statusCode = 404;
        } else {
          res.statusCode = 200;
          res.headers.set('etag', _etags[path] ?? '"v0"');
        }
      case 'PUT':
        final body = await utf8.decoder.bind(request).join();
        final exists = await file.exists();
        final currentEtag = exists ? (_etags[path] ?? '"v0"') : null;
        final ifMatch = request.headers.value('if-match');
        final ifNone = request.headers.value('if-none-match');
        if (forceNextPut412) {
          forceNextPut412 = false;
          res.statusCode = 412;
        } else if (ifNone == '*' && exists) {
          res.statusCode = 412;
        } else if (ifMatch != null && currentEtag != ifMatch) {
          res.statusCode = 412;
        } else {
          await file.parent.create(recursive: true);
          await file.writeAsString(body);
          final nextEtag = '"v${++_rev}"';
          _etags[path] = nextEtag;
          res.statusCode = 200;
          res.headers.set('etag', nextEtag);
        }
      case 'DELETE':
        if (!await file.exists()) {
          res.statusCode = 404;
        } else {
          await file.delete();
          _etags.remove(path);
          res.statusCode = 204;
        }
      default:
        res.statusCode = 405;
    }
    await res.close();
  }
}

class _PersistentS3Device {
  _PersistentS3Device({
    required this.dbFile,
    required this.config,
    required this.passphrase,
    this.usePrefs = false,
  });

  final File dbFile;
  final CloudS3Config config;
  final String passphrase;
  final bool usePrefs;

  late AppDatabase db;
  late CloudSyncEngine engine;
  late SyncSnapshotStore snapshots;
  late CloudSyncStateStore states;
  final Map<String, Object> _prefsBacking = {};

  Future<void> open() async {
    if (usePrefs) {
      SharedPreferences.setMockInitialValues(
        Map<String, Object>.from(_prefsBacking),
      );
      final prefs = await SharedPreferences.getInstance();
      snapshots = PrefsSyncSnapshotStore(prefs);
      states = PrefsCloudSyncStateStore(prefs);
    } else {
      snapshots = MemorySnapshotStore();
      states = MemoryCloudStateStore();
    }
    db = AppDatabase.forTesting(NativeDatabase(dbFile));
    engine = CloudSyncEngine(
      db: db,
      backend: S3Backend(config: config),
      snapshots: snapshots,
      stateStore: states,
      cipher: CloudStateCipher.fromPassphrase(passphrase, iterations: 1000),
    );
  }

  Future<void> close() async {
    if (usePrefs) {
      final prefs = await SharedPreferences.getInstance();
      _prefsBacking
        ..clear()
        ..addAll({
          for (final k in prefs.getKeys()) k: prefs.get(k)!,
        });
    }
    await db.close();
  }

  Future<int> createTodo(String summary, {String? description}) async {
    final cal = await (db.select(db.calendars)..limit(1)).getSingle();
    final id = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: cal.id,
            summary: summary,
            description: Value(description),
            status: const Value('NEEDS-ACTION'),
          ),
        );
    await RecordScope.run(db, (_) async {
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    });
    return id;
  }

  Future<void> updateTodo(int id, {String? summary, String? description}) async {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        summary: summary == null ? const Value.absent() : Value(summary),
        description: description == null
            ? const Value.absent()
            : Value(description),
      ),
    );
    await RecordScope.run(db, (_) async {
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    });
  }

  Future<void> deleteTodo(int id) async {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(deletedAt: Value(DateTime.now().toUtc())),
    );
    await RecordScope.run(db, (_) async {
      await SyncOutbox.enqueueDelete(db, RecordType.todo, id);
    });
  }
}

void main() {
  test('two real file-backed devices sync over HTTP S3 with encryption, conflicts, tombstones, 412 retry and restart', () async {
    final tempRoot = await Directory.systemTemp.createTemp('dayspark_s3_e2e_');
    final serverDir = Directory('${tempRoot.path}${Platform.pathSeparator}s3');
    final s3 = await _LocalS3Server.start(rootDir: serverDir);

    final config = CloudS3Config(
      endpoint: s3.endpoint,
      region: 'us-east-1',
      bucket: 'dayspark-e2e',
      pathPrefix: 'team-a',
      accessKey: 'e2e-access',
      secretKey: 'e2e-secret',
    );
    final devA = _PersistentS3Device(
      dbFile: File('${tempRoot.path}${Platform.pathSeparator}device_a.sqlite'),
      config: config,
      passphrase: 'shared-e2e-passphrase',
    );
    final devB = _PersistentS3Device(
      dbFile: File('${tempRoot.path}${Platform.pathSeparator}device_b.sqlite'),
      config: config,
      passphrase: 'shared-e2e-passphrase',
      usePrefs: true,
    );

    try {
      await devA.open();
      await devB.open();

      // 1. Device A creates a todo and syncs encrypted to S3.
      final idA = await devA.createTodo('S3 thesis draft', description: 'v1');
      expect(await devA.engine.syncNow(), isTrue);

      final rawOnDisk = await File(
        '${serverDir.path}${Platform.pathSeparator}dayspark-e2e${Platform.pathSeparator}team-a${Platform.pathSeparator}dayspark${Platform.pathSeparator}state.json',
      ).readAsString();
      expect(CloudStateCipher.isEncryptedDocument(rawOnDisk), isTrue);
      expect(rawOnDisk, isNot(contains('S3 thesis draft')));

      // 2. Device B pulls and decrypts.
      expect(await devB.engine.syncNow(), isTrue);
      final onB = await (devB.db.select(devB.db.todos)
            ..where((t) => t.summary.equals('S3 thesis draft')))
          .getSingle();
      expect(onB.description, 'v1');

      // 3. Offline concurrent edits on different fields merge cleanly with 412 retry.
      await devA.updateTodo(idA, summary: 'S3 thesis ch3');
      await devB.updateTodo(onB.id, description: 'v2 notes');
      expect(await devA.engine.syncNow(), isTrue);
      s3.forceNextPut412 = true;
      expect(await devB.engine.syncNow(), isTrue);
      expect(await devA.engine.syncNow(), isTrue);

      final mergedA = await (devA.db.select(devA.db.todos)
            ..where((t) => t.id.equals(idA)))
          .getSingle();
      final mergedB = await (devB.db.select(devB.db.todos)
            ..where((t) => t.id.equals(onB.id)))
          .getSingle();
      expect(mergedA.summary, 'S3 thesis ch3');
      expect(mergedA.description, 'v2 notes');
      expect(mergedB.summary, 'S3 thesis ch3');
      expect(mergedB.description, 'v2 notes');

      // 4. Same-field LWW conflict: later write (B) wins.
      await devA.updateTodo(idA, summary: 'A title');
      expect(await devA.engine.syncNow(), isTrue);
      await devB.updateTodo(onB.id, summary: 'B title');
      expect(await devB.engine.syncNow(), isTrue);
      expect(await devA.engine.syncNow(), isTrue);
      expect(
        (await (devA.db.select(devA.db.todos)..where((t) => t.id.equals(idA)))
                .getSingle())
            .summary,
        'B title',
      );

      // 5. Tombstone deletion propagates A -> B.
      await devA.deleteTodo(idA);
      expect(await devA.engine.syncNow(), isTrue);
      expect(await devB.engine.syncNow(), isTrue);
      final deletedOnB = await (devB.db.select(devB.db.todos)
            ..where((t) => t.id.equals(onB.id)))
          .getSingle();
      expect(deletedOnB.deletedAt, isNotNull);

      // 6. Restart recovery: close and reopen Device B from disk + prefs.
      final etagBeforeRestart = await devB.states.readEtag();
      expect(etagBeforeRestart, isNotNull);
      await devB.close();
      await devB.open();
      expect(await devB.states.isProvisioned(), isTrue);
      expect(await devB.states.readEtag(), etagBeforeRestart);
      await devA.createTodo('After S3 restart');
      expect(await devA.engine.syncNow(), isTrue);
      expect(await devB.engine.syncNow(), isTrue);
      final afterRestart = await (devB.db.select(devB.db.todos)
            ..where((t) => t.summary.equals('After S3 restart')))
          .getSingleOrNull();
      expect(afterRestart, isNotNull);
    } finally {
      await devA.close();
      await devB.close();
      await s3.close();
      if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
    }
  });
}
