import 'dart:async';
import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_backend.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_engine.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_state.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:dayspark/domain/sync/sync_engine.dart' show SyncPhase;
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sync_test_support.dart';
import 'cloud_test_support.dart';

String _uuidV7At(DateTime time, {int suffix = 1}) {
  final msHex = time.toUtc().millisecondsSinceEpoch.toRadixString(16).padLeft(12, '0');
  final tailHex = suffix.toRadixString(16).padLeft(12, '0');
  return '${msHex.substring(0, 8)}-${msHex.substring(8, 12)}-7000-8000-$tailHex';
}

class _GatedCloudBackend implements CloudSyncBackend {
  _GatedCloudBackend({this.readCompleter});

  final Completer<CloudFileSnapshot?>? readCompleter;
  int writes = 0;

  @override
  String get displayTarget => 'memory://gated';

  @override
  Future<void> ensureReady() async {}

  @override
  Future<List<CloudFileEntry>> list() async => const [];

  @override
  Future<CloudFileSnapshot?> read() async {
    if (readCompleter != null) return readCompleter!.future;
    return null;
  }

  @override
  Future<String> write({required String body, required String? ifMatch}) async {
    writes++;
    return 'etag-$writes';
  }

  @override
  Future<void> delete({String? ifMatch}) async {}
}

class _HookedSnapshotStore implements SyncSnapshotStore {
  _HookedSnapshotStore(this.inner, {this.onRead});

  final MemorySnapshotStore inner;
  final Future<void> Function(int readIndex, String recordId)? onRead;
  int reads = 0;

  @override
  Future<SyncSnapshot?> read(String recordId) async {
    reads++;
    if (onRead != null) await onRead!(reads, recordId);
    return inner.read(recordId);
  }

  @override
  Future<void> write(String recordId, SyncSnapshot snapshot) =>
      inner.write(recordId, snapshot);

  @override
  Future<void> remove(String recordId) => inner.remove(recordId);

  @override
  Future<void> clear() => inner.clear();
}

class _Device {
  _Device(this.db, this.snapshots, this.states, this.backend, {this.cipher});

  factory _Device.open(MemoryCloudBackend backend, {CloudStateCipher? cipher}) =>
      _Device(
        AppDatabase.forTesting(NativeDatabase.memory()),
        MemorySnapshotStore(),
        MemoryCloudStateStore(),
        backend,
        cipher: cipher,
      );

  final AppDatabase db;
  final MemorySnapshotStore snapshots;
  final MemoryCloudStateStore states;
  final MemoryCloudBackend backend;
  final CloudStateCipher? cipher;
  late final CloudSyncEngine engine = CloudSyncEngine(
    db: db,
    backend: backend,
    snapshots: snapshots,
    stateStore: states,
    cipher: cipher,
    clock: () => DateTime.utc(2026, 11, 14, 10),
  );

  Future<void> close() => db.close();

  Future<int> seedTodo(String summary) async {
    final calendarId = (await (db.select(
      db.calendars,
    )..limit(1)).getSingle()).id;
    return db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            status: const Value('NEEDS-ACTION'),
          ),
        );
  }

  Future<void> editSummary(int id, String summary) async {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(summary: Value(summary)),
    );
    await RecordScope.run(db, (_) async {
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    });
  }

  Future<void> softDelete(int id) async {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(deletedAt: Value(DateTime.utc(2026, 11, 14, 9))),
    );
    await RecordScope.run(db, (_) async {
      await SyncOutbox.enqueueDelete(db, RecordType.todo, id);
    });
  }

  Future<Todo?> todoBySummary(String summary) =>
      (db.select(db.todos)..where((t) => t.summary.equals(summary)))
          .getSingleOrNull();
}

void main() {
  late MemoryCloudBackend backend;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    backend = MemoryCloudBackend();
  });

  test('the first round sends every existing row and drains the outbox', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('buy milk');
    await a.seedTodo('call mum');

    expect(await a.engine.syncNow(), isTrue);

    final document = CloudSyncState.fromJson(
      jsonDecode(backend.body!) as Map<String, dynamic>,
    );
    // The seeded default calendar is part of the dataset too: a drive has no
    // capability backfill, so the first round must carry it or the other
    // device has no calendar to attach the todos to.
    expect(document.records, hasLength(3));
    expect(
      document.records.values.where(
        (e) => e.record.type == RecordType.calendar,
      ),
      hasLength(1),
    );
    expect(
      document.records.values.where((e) => e.record.type == RecordType.todo),
      hasLength(2),
    );
    expect(await (a.db.select(a.db.syncOutbox)).get(), isEmpty);
    expect(a.states.provisioned, isTrue);
    expect(a.states.etag, backend.etag);
  });

  test('a round with nothing to send does not rewrite the document', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('buy milk');
    await a.engine.syncNow();
    final writes = backend.writes;

    expect(await a.engine.syncNow(), isTrue);
    expect(backend.writes, writes);
  });

  test('a second device restores everything and its edit flows back', () async {
    final a = _Device.open(backend);
    final b = _Device.open(backend);
    addTearDown(a.close);
    addTearDown(b.close);
    await a.seedTodo('buy milk');
    await a.engine.syncNow();

    await b.engine.syncNow();
    final restored = await b.todoBySummary('buy milk');
    expect(restored, isNotNull);
    expect(restored!.syncId, isNotNull);

    await b.editSummary(restored.id, 'buy oat milk');
    await b.engine.syncNow();
    await a.engine.syncNow();

    expect(await a.todoBySummary('buy milk'), isNull);
    expect((await a.todoBySummary('buy oat milk'))!.syncId, restored.syncId);
  });

  test('a deletion on one device deletes it on the other', () async {
    final a = _Device.open(backend);
    final b = _Device.open(backend);
    addTearDown(a.close);
    addTearDown(b.close);
    final id = await a.seedTodo('buy milk');
    await a.engine.syncNow();

    await b.engine.syncNow();
    expect(await b.todoBySummary('buy milk'), isNotNull);

    await a.softDelete(id);
    await a.engine.syncNow();
    await b.engine.syncNow();

    final onB = await b.todoBySummary('buy milk');
    expect(onB, isNotNull);
    expect(onB!.deletedAt, isNotNull);
  });

  test('repeating a round never duplicates records', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('buy milk');
    for (var i = 0; i < 4; i++) {
      expect(await a.engine.syncNow(), isTrue);
    }
    final document = CloudSyncState.fromJson(
      jsonDecode(backend.body!) as Map<String, dynamic>,
    );
    expect(document.records, hasLength(2));
    expect(
      document.records.values.where((e) => e.record.type == RecordType.todo),
      hasLength(1),
    );
  });

  test('a lost race re-reads and merges instead of overwriting the peer', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('mine');

    final peerState = mergeCloudOps(
      state: CloudSyncState.empty(),
      ops: [
        const CloudOp(
          opId: 'op-peer',
          recordId: 'peer-todo',
          type: RecordType.todo,
          op: OpType.upsert,
          fields: {'summary': 'theirs'},
          baseRev: 0,
        ),
      ],
      now: DateTime.utc(2026, 11, 14, 9),
    ).state;
    backend.dropNextWrites = 1;
    backend.peerBody = jsonEncode(peerState.toJson());

    expect(await a.engine.syncNow(), isTrue);

    final document = CloudSyncState.fromJson(
      jsonDecode(backend.body!) as Map<String, dynamic>,
    );
    expect(document.records.keys, contains('peer-todo'));
    expect(document.records, hasLength(3));
    expect(
      document.records.values.where((e) => e.record.payload['summary'] == 'theirs'),
      hasLength(1),
    );
    expect(backend.writes, 2);
  });

  test('a switched source starts from a clean diff base', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('buy milk');
    await a.engine.syncNow();
    expect(a.snapshots.values, isNotEmpty);

    final prefs = await SharedPreferences.getInstance();
    final sources = PrefsCloudSyncSourceStore(prefs);
    final cursors = PrefsSyncCursorStore(prefs);
    await cursors.write(12);
    final switcher = CloudSourceSwitch(
      sources: sources,
      stateStore: a.states,
      cursorStore: cursors,
      snapshots: a.snapshots,
    );
    await switcher.switchTo(CloudSyncSource.webdav);

    expect(sources.read(), CloudSyncSource.webdav);
    expect(a.snapshots.values, isEmpty);
    expect(a.states.etag, isNull);
    expect(a.states.provisioned, isFalse);
    expect(await cursors.read(), isNull);
  });

  test('a source switch re-sends rows that already had a syncId', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    await a.seedTodo('buy milk');
    await a.engine.syncNow();
    final todo = await a.todoBySummary('buy milk');
    final syncId = todo!.syncId!;
    expect(syncId, isNotEmpty);
    expect(a.snapshots.values.keys, contains(syncId));

    // What a switch leaves behind: valid rows, no diff base, no validator.
    await a.states.clear();
    await a.snapshots.clear();

    final freshDestination = MemoryCloudBackend();
    final afterSwitch = CloudSyncEngine(
      db: a.db,
      backend: freshDestination,
      snapshots: a.snapshots,
      stateStore: a.states,
      clock: () => DateTime.utc(2026, 11, 14, 11),
    );
    expect(await afterSwitch.syncNow(), isTrue);

    final document = CloudSyncState.fromJson(
      jsonDecode(freshDestination.body!) as Map<String, dynamic>,
    );
    expect(document.records.keys, contains(syncId));
    expect(document.records[syncId]!.record.payload['summary'], 'buy milk');
    // The calendar was re-registered as well, not just the row that changed.
    expect(
      document.records.values.where(
        (e) => e.record.type == RecordType.calendar,
      ),
      hasLength(1),
    );
  });

  test('a full snapshot resets serverRev and queues project spaces only', () async {
    final a = _Device.open(backend);
    addTearDown(a.close);
    final id = await a.seedTodo('buy milk');
    await (a.db.update(a.db.todos)..where((t) => t.id.equals(id))).write(
      const TodosCompanion(serverRev: Value(7)),
    );
    final spaceId = await a.db
        .into(a.db.spaces)
        .insert(
          SpacesCompanion.insert(
            slug: 'research',
            name: 'Research',
            serverRev: const Value(4),
          ),
        );

    await SyncOutbox.enqueueFullSnapshot(a.db);

    final todo = await (a.db.select(
      a.db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    final space = await (a.db.select(
      a.db.spaces,
    )..where((t) => t.id.equals(spaceId))).getSingle();
    expect(todo.serverRev, 0);
    expect(space.serverRev, 0);
    final entries = await a.db.select(a.db.syncOutbox).get();
    final todoOp = entries.firstWhere((e) => e.recordId == todo.syncId);
    expect(todoOp.baseRev, 0);
    expect(
      entries.map((e) => e.type),
      containsAll([RecordType.calendar.wireName, RecordType.space.wireName]),
    );
    expect(
      entries.where((e) => e.type == RecordType.space.wireName),
      hasLength(1),
    );
  });

  test('encrypted sync hides payload on remote and refuses wrong passphrase', () async {
    final rightCipher = CloudStateCipher.fromPassphrase(
      'alpha-secret',
      iterations: 1000,
    );
    final wrongCipher = CloudStateCipher.fromPassphrase(
      'beta-wrong',
      iterations: 1000,
    );
    final a = _Device.open(backend, cipher: rightCipher);
    final bRight = _Device.open(backend, cipher: rightCipher);
    final cWrong = _Device.open(backend, cipher: wrongCipher);
    final dNoKey = _Device.open(backend);
    addTearDown(a.close);
    addTearDown(bRight.close);
    addTearDown(cWrong.close);
    addTearDown(dNoKey.close);

    await a.seedTodo('top secret note');
    expect(await a.engine.syncNow(), isTrue);
    expect(CloudStateCipher.isEncryptedDocument(backend.body!), isTrue);
    expect(backend.body, isNot(contains('top secret note')));

    final savedBody = backend.body;
    final savedWrites = backend.writes;

    // Wrong passphrase fails cleanly and never overwrites the remote document.
    expect(await cWrong.engine.syncNow(), isFalse);
    expect(cWrong.engine.status.phase, SyncPhase.error);
    expect(
      cWrong.engine.status.lastError,
      contains('CloudDecryptionException'),
    );
    expect(backend.body, savedBody);
    expect(backend.writes, savedWrites);

    // Missing passphrase on encrypted remote also fails without overwriting.
    expect(await dNoKey.engine.syncNow(), isFalse);
    expect(dNoKey.engine.status.lastError, contains('Remote document is encrypted'));
    expect(backend.body, savedBody);
    expect(backend.writes, savedWrites);

    // Peer with matching passphrase restores cleanly.
    expect(await bRight.engine.syncNow(), isTrue);
    expect(await bRight.todoBySummary('top secret note'), isNotNull);
  });

  test('enabling encryption upgrades an existing plaintext document', () async {
    final plain = _Device.open(backend);
    addTearDown(plain.close);
    await plain.seedTodo('upgrade me');
    expect(await plain.engine.syncNow(), isTrue);
    expect(CloudStateCipher.isEncryptedDocument(backend.body!), isFalse);

    final encrypted = CloudSyncEngine(
      db: plain.db,
      backend: backend,
      snapshots: plain.snapshots,
      stateStore: plain.states,
      cipher: CloudStateCipher.fromPassphrase('upgrade-pw', iterations: 1000),
      clock: () => DateTime.utc(2026, 11, 14, 11),
    );
    expect(await encrypted.syncNow(), isTrue);
    expect(CloudStateCipher.isEncryptedDocument(backend.body!), isTrue);
    expect(backend.body, isNot(contains('upgrade me')));
  });

  test('a source without a registered client ID cannot be selected', () async {
    final prefs = await SharedPreferences.getInstance();
    final switcher = CloudSourceSwitch(
      sources: PrefsCloudSyncSourceStore(prefs),
      stateStore: MemoryCloudStateStore(),
      cursorStore: MemoryCursorStore(),
      snapshots: MemorySnapshotStore(),
    );
    expect(
      () => switcher.switchTo(CloudSyncSource.quark),
      throwsArgumentError,
    );
  });

  test('an older offline edit does not resurrect a record deleted on peer', () async {
    final a = _Device.open(backend);
    final b = _Device.open(backend);
    addTearDown(a.close);
    addTearDown(b.close);

    final idOnA = await a.seedTodo('shared task');
    await a.engine.syncNow();
    await b.engine.syncNow();
    final onB = await b.todoBySummary('shared task');
    expect(onB, isNotNull);

    // Device B edits offline with an earlier timestamp than A's tombstone.
    final olderAt = DateTime.utc(2026, 11, 14, 9, 59);
    await b.editSummary(onB!.id, 'offline edit');
    final entry = await (b.db.select(
      b.db.syncOutbox,
    )..where((t) => t.recordId.equals(onB.syncId!))).getSingle();
    final updatedPayload = jsonDecode(entry.payloadJson!) as Map<String, dynamic>;
    updatedPayload['updatedAt'] = olderAt.toIso8601String();
    await (b.db.update(b.db.syncOutbox)
          ..where((t) => t.recordId.equals(onB.syncId!)))
        .write(
          SyncOutboxCompanion(
            opId: Value(_uuidV7At(olderAt)),
            payloadJson: Value(jsonEncode(updatedPayload)),
            createdAt: Value(olderAt),
          ),
        );

    // Device A deletes and pushes at 10:00 (after B's offline edit).
    await a.softDelete(idOnA);
    await a.engine.syncNow();

    // Device B reconnects later; tombstone wins and local row is soft-deleted.
    expect(await b.engine.syncNow(), isTrue);
    expect(b.engine.status.lastRejected, ['conflict']);
    final remoteDoc = CloudSyncState.fromJson(
      jsonDecode(backend.body!) as Map<String, dynamic>,
    );
    expect(remoteDoc.records[onB.syncId!]!.record.deleted, isTrue);
    final afterOnB = await (b.db.select(
      b.db.todos,
    )..where((t) => t.syncId.equals(onB.syncId!))).getSingle();
    expect(afterOnB.deletedAt, isNotNull);
    expect(await (b.db.select(b.db.syncOutbox)).get(), isEmpty);
  });

  test('an unprovisioned device failing to decrypt does not run baseline sweep', () async {
    final cipher = CloudStateCipher.fromPassphrase(
      'vault-secret',
      iterations: 1000,
    );
    final a = _Device.open(backend, cipher: cipher);
    final bNoKey = _Device.open(backend);
    addTearDown(a.close);
    addTearDown(bNoKey.close);

    await a.seedTodo('encrypted item');
    expect(await a.engine.syncNow(), isTrue);

    final idOnB = await bNoKey.seedTodo('local item');
    await (bNoKey.db.update(bNoKey.db.todos)..where((t) => t.id.equals(idOnB)))
        .write(const TodosCompanion(serverRev: Value(5)));

    expect(await bNoKey.engine.syncNow(), isFalse);
    expect(bNoKey.engine.status.lastError, contains('Remote document is encrypted'));
    expect(await (bNoKey.db.select(bNoKey.db.syncOutbox)).get(), isEmpty);
    final rowOnB = await (bNoKey.db.select(
      bNoKey.db.todos,
    )..where((t) => t.id.equals(idOnB))).getSingle();
    expect(rowOnB.serverRev, 5);
  });

  test('readTargetUri detects WebDAV and S3 target changes without secure storage', () async {
    SharedPreferences.setMockInitialValues({
      'cloud_webdav_base_url': 'https://dav.example.com',
      'cloud_webdav_document_path': '/a/state.json',
      'cloud_s3_endpoint': 'https://s3.example.com',
      'cloud_s3_bucket': 'my-bucket',
      'cloud_s3_path_prefix': 'v1',
      'cloud_s3_force_path_style': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final davStore = PrefsCloudWebDavConfigStore(prefs);
    expect(davStore.readTargetUri(), 'https://dav.example.com/a/state.json');
    expect(
      davStore.readTargetUri(),
      isNot(
        const CloudWebDavConfig(
          baseUrl: 'https://dav.example.com',
          documentPath: '/b/state.json',
        ).documentUri.toString(),
      ),
    );

    final s3Store = PrefsCloudS3ConfigStore(prefs);
    expect(
      s3Store.readTargetUri(),
      'https://s3.example.com/my-bucket/v1/dayspark/state.json',
    );
    expect(
      s3Store.readTargetUri(),
      isNot(
        const CloudS3Config(
          endpoint: 'https://s3.example.com',
          bucket: 'my-bucket',
          accessKey: '',
          secretKey: '',
          pathPrefix: 'v2',
        ).documentUri.toString(),
      ),
    );
  });

  test(
    'editing or clearing an inactive cloud source preserves active snapshots and sync state',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      final secure = <String, String>{};
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map<dynamic, dynamic>?;
            final key = args?['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secure[key];
              case 'write':
                if (key != null && args?['value'] is String) {
                  secure[key] = args!['value'] as String;
                }
                return null;
              case 'delete':
                if (key != null) secure.remove(key);
                return null;
              default:
                return null;
            }
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      SharedPreferences.setMockInitialValues({
        'cloud_sync_source': CloudSyncSource.daysparkServer.name,
        'cloud_webdav_base_url': 'https://dav.example.com',
        'cloud_webdav_document_path': '/a/state.json',
        'cloud_s3_endpoint': 'https://s3.example.com',
        'cloud_s3_bucket': 'my-bucket',
        'cloud_s3_path_prefix': 'v1',
        'cloud_s3_force_path_style': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final snapshots = PrefsSyncSnapshotStore(prefs);
      final stateStore = PrefsCloudSyncStateStore(prefs);
      await snapshots.write(
        'todo:1',
        const SyncSnapshot(rev: 1, payload: {'summary': 'active baseline'}),
      );
      await stateStore.writeEtag('"active-etag"');
      await stateStore.markProvisioned();

      final container = ProviderContainer(
        overrides: [
          syncSettingsProvider.overrideWith(
            (ref) async => SyncSettings(
              prefs: prefs,
              baseUrl: 'https://server.example.com',
              deviceId: 'dev-1',
              source: PrefsCloudSyncSourceStore(prefs).read(),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final controller = container.read(cloudSyncControllerProvider);

      // Inactive WebDAV save & clear must preserve server sync snapshots/state.
      await controller.saveWebDav(
        const CloudWebDavConfig(
          baseUrl: 'https://dav.example.com',
          documentPath: '/b/state.json',
        ),
      );
      expect((await snapshots.read('todo:1'))?.payload, {
        'summary': 'active baseline',
      });
      expect(await stateStore.readEtag(), '"active-etag"');
      await controller.clearWebDav();
      expect((await snapshots.read('todo:1'))?.payload, {
        'summary': 'active baseline',
      });
      expect(await stateStore.readEtag(), '"active-etag"');

      // Inactive S3 save & clear must preserve server sync snapshots/state.
      await controller.saveS3(
        const CloudS3Config(
          endpoint: 'https://s3.example.com',
          bucket: 'my-bucket',
          accessKey: '',
          secretKey: '',
          pathPrefix: 'v2',
        ),
      );
      expect((await snapshots.read('todo:1'))?.payload, {
        'summary': 'active baseline',
      });
      expect(await stateStore.readEtag(), '"active-etag"');
      await controller.clearS3();
      expect((await snapshots.read('todo:1'))?.payload, {
        'summary': 'active baseline',
      });
      expect(await stateStore.readEtag(), '"active-etag"');

      // Switching active source to WebDAV: changing its target clears snapshots/state.
      await PrefsCloudSyncSourceStore(prefs).write(CloudSyncSource.webdav);
      await PrefsCloudWebDavConfigStore(prefs).save(
        const CloudWebDavConfig(
          baseUrl: 'https://dav.example.com',
          documentPath: '/a/state.json',
        ),
      );
      container.invalidate(syncSettingsProvider);
      await controller.saveWebDav(
        const CloudWebDavConfig(
          baseUrl: 'https://dav.example.com',
          documentPath: '/c/state.json',
        ),
      );
      expect(await snapshots.read('todo:1'), isNull);
      expect(await stateStore.readEtag(), isNull);
    },
  );

  test(
    'P1: collapsed offline edit keeps latest edit timestamp (T2 > T1 wins over tombstone)',
    () async {
      final t0 = DateTime.utc(2026, 11, 14, 9, 59, 0);
      final t1 = DateTime.utc(2026, 11, 14, 10, 0, 0);
      final t2 = DateTime.utc(2026, 11, 14, 10, 0, 30);

      final a = _Device.open(backend);
      final b = _Device.open(backend);
      addTearDown(a.close);
      addTearDown(b.close);

      final idOnA = await a.seedTodo('shared');
      await a.engine.syncNow();
      await b.engine.syncNow();
      final onB = await b.todoBySummary('shared');
      expect(onB, isNotNull);

      // Device B deletes at T1 and pushes.
      await b.softDelete(onB!.id);
      await (b.db.update(b.db.syncOutbox)
            ..where((t) => t.recordId.equals(onB.syncId!)))
          .write(
            SyncOutboxCompanion(
              opId: Value(_uuidV7At(t1, suffix: 2)),
              createdAt: Value(t1),
            ),
          );
      await b.engine.syncNow();

      // Device A edited at T0 and edited again at T2: outbox retains oldest
      // createdAt = T0, but opId (UUIDv7) and payload.updatedAt carry T2.
      await a.editSummary(idOnA, 'edited at T2');
      final aEntry = await (a.db.select(
        a.db.syncOutbox,
      )..where((t) => t.recordId.equals(onB.syncId!))).getSingle();
      final aPayload = jsonDecode(aEntry.payloadJson!) as Map<String, dynamic>;
      aPayload['updatedAt'] = t2.toIso8601String();
      await (a.db.update(a.db.syncOutbox)
            ..where((t) => t.recordId.equals(onB.syncId!)))
          .write(
            SyncOutboxCompanion(
              opId: Value(_uuidV7At(t2, suffix: 3)),
              payloadJson: Value(jsonEncode(aPayload)),
              createdAt: Value(t0),
            ),
          );

      expect(await a.engine.syncNow(), isTrue);
      final doc = CloudSyncState.fromJson(
        jsonDecode(backend.body!) as Map<String, dynamic>,
      );
      final remote = doc.records[onB.syncId!]!.record;
      expect(remote.deleted, isFalse);
      expect(remote.payload['summary'], 'edited at T2');
    },
  );

  test(
    'SB-06: stop() during in-flight round prevents etag, provisioned, and snapshot writes',
    () async {
      final readGate = Completer<CloudFileSnapshot?>();
      final gated = _GatedCloudBackend(readCompleter: readGate);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final snapshots = MemorySnapshotStore();
      final states = MemoryCloudStateStore();
      final engine = CloudSyncEngine(
        db: db,
        backend: gated,
        snapshots: snapshots,
        stateStore: states,
        clock: () => DateTime.utc(2026, 11, 14, 10),
      );

      final remoteDoc = mergeCloudOps(
        state: CloudSyncState.empty(),
        ops: const [
          CloudOp(
            opId: 'op-remote',
            recordId: 'todo-remote',
            type: RecordType.todo,
            op: OpType.upsert,
            fields: {'calendarId': 1, 'summary': 'from peer'},
            baseRev: 0,
          ),
        ],
        now: DateTime.utc(2026, 11, 14, 9),
      ).state;

      final roundFuture = engine.syncNow();
      await engine.stop();
      readGate.complete(
        CloudFileSnapshot(body: jsonEncode(remoteDoc.toJson()), etag: 'e1'),
      );

      expect(await roundFuture, isFalse);
      expect(gated.writes, 0);
      expect(states.etag, isNull);
      expect(states.provisioned, isFalse);
      expect(snapshots.values, isEmpty);
      expect(await db.select(db.todos).get(), isEmpty);
    },
  );

  test(
    'SB-06: syncNow() awaits in-flight round and returns its actual failure result',
    () async {
      final readGate = Completer<CloudFileSnapshot?>();
      final gated = _GatedCloudBackend(readCompleter: readGate);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final engine = CloudSyncEngine(
        db: db,
        backend: gated,
        snapshots: MemorySnapshotStore(),
        stateStore: MemoryCloudStateStore(),
        clock: () => DateTime.utc(2026, 11, 14, 10),
      );

      final first = engine.syncNow();
      final second = engine.syncNow();
      readGate.completeError(
        const CloudBackendException('server down', statusCode: 500),
      );

      expect(await first, isFalse);
      expect(await second, isFalse);
    },
  );

  test(
    'P1: stop() after applying first remote record rolls back without writing premature snapshots',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final backingSnapshots = MemorySnapshotStore();
      final states = MemoryCloudStateStore();

      final remoteDoc = mergeCloudOps(
        state: CloudSyncState.empty(),
        ops: const [
          CloudOp(
            opId: 'op-1',
            recordId: 'todo-remote-1',
            type: RecordType.todo,
            op: OpType.upsert,
            fields: {'calendarId': 1, 'summary': 'Remote one'},
            baseRev: 0,
          ),
          CloudOp(
            opId: 'op-2',
            recordId: 'todo-remote-2',
            type: RecordType.todo,
            op: OpType.upsert,
            fields: {'calendarId': 1, 'summary': 'Remote two'},
            baseRev: 0,
          ),
        ],
        now: DateTime.utc(2026, 11, 14, 9),
      ).state;
      backend.body = jsonEncode(remoteDoc.toJson());
      backend.etag = 'etag-initial';

      late final CloudSyncEngine stoppedEngine;
      var stopTriggered = false;
      final hooked = _HookedSnapshotStore(
        backingSnapshots,
        onRead: (readIndex, recordId) async {
          // Trigger stop() right after the first remote record has been
          // applied inside RecordScope.run (on the second record's read).
          // Note: pre-commit _buildOps reads snapshots only when outbox has
          // local rows, which is empty after marking provisioned.
          if (!stopTriggered && readIndex == 2) {
            stopTriggered = true;
            await stoppedEngine.stop();
          }
        },
      );
      await states.markProvisioned();
      stoppedEngine = CloudSyncEngine(
        db: db,
        backend: backend,
        snapshots: hooked,
        stateStore: states,
        clock: () => DateTime.utc(2026, 11, 14, 10),
      );

      expect(await stoppedEngine.syncNow(), isFalse);
      expect(stopTriggered, isTrue);
      // Transaction rolled back and neither snapshot nor etag was persisted.
      expect(await db.select(db.todos).get(), isEmpty);
      expect(backingSnapshots.values, isEmpty);
      expect(states.etag, isNull);

      // Re-opening sync against the same source pulls both records cleanly.
      final resumed = CloudSyncEngine(
        db: db,
        backend: backend,
        snapshots: backingSnapshots,
        stateStore: states,
        clock: () => DateTime.utc(2026, 11, 14, 10, 1),
      );
      expect(await resumed.syncNow(), isTrue);
      final todos = await db.select(db.todos).get();
      expect(
        todos.map((t) => t.summary),
        containsAll(['Remote one', 'Remote two']),
      );
      expect(
        backingSnapshots.values.keys,
        containsAll(['todo-remote-1', 'todo-remote-2']),
      );
    },
  );
}
