import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

Uri _uri(String path) => Uri.parse('http://localhost$path');

Future<Response> _request(
  Handler handler,
  String method,
  String path, {
  List<int>? bytes,
  Map<String, Object?>? body,
  String? token,
}) async {
  return await handler(
    Request(
      method,
      _uri(path),
      headers: {
        if (body != null) 'content-type': 'application/json',
        if (bytes != null) 'content-type': 'application/octet-stream',
        if (token != null) 'authorization': 'Bearer $token',
      },
      body: bytes ?? (body == null ? null : jsonEncode(body)),
    ),
  );
}

Future<Map<String, dynamic>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

Future<({String token, String userId})> _register(
  AppServer app,
  String email,
) async {
  final response = await _request(
    app.handler,
    'POST',
    '/auth/register',
    body: {'email': email, 'password': 'password123'},
  );
  expect(response.statusCode, 201);
  final json = await _json(response);
  return (
    token: json['accessToken'] as String,
    userId: json['userId'] as String,
  );
}

Future<String> _upload(
  AppServer app,
  String token,
  List<int> bytes,
) async {
  final response = await _request(
    app.handler,
    'POST',
    '/attachments/upload',
    token: token,
    bytes: bytes,
  );
  expect(response.statusCode, 200);
  return (await _json(response))['serverFileRef'] as String;
}

Future<List<dynamic>> _pushOps(
  AppServer app,
  String token,
  List<Map<String, Object?>> ops,
) async {
  final response = await _request(
    app.handler,
    'POST',
    '/sync/push',
    token: token,
    body: {'deviceId': 'dev-gc', 'ops': ops},
  );
  expect(response.statusCode, 200);
  return (await _json(response))['results'] as List<dynamic>;
}

int _dirBytes(Directory storage, String userId) {
  final dir = Directory('${storage.path}/$userId');
  if (!dir.existsSync()) return 0;
  var total = 0;
  for (final entity in dir.listSync(followLinks: false)) {
    if (entity is File) total += entity.lengthSync();
  }
  return total;
}

File _blobFile(Directory storage, String userId, String ref) =>
    File('${storage.path}/$userId/$ref');

void main() {
  late Directory storage;
  late DateTime now;
  late AppServer app;
  late String tokenA;
  late String userA;
  late String tokenB;
  late String userB;

  const grace = Duration(hours: 1);

  setUp(() async {
    storage = Directory.systemTemp.createTempSync('dayspark_att_gc_test');
    now = DateTime.now().toUtc();
    app = AppServer(
      Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        attachmentDir: storage.path,
        maxUserAttachmentBytes: 100,
        attachmentOrphanGracePeriod: grace,
        attachmentOrphanSweepInterval: Duration.zero,
        allowOpenRegister: true,
      ),
      clock: () => now,
    );
    final a = await _register(app, 'gc-a@example.com');
    tokenA = a.token;
    userA = a.userId;
    final b = await _register(app, 'gc-b@example.com');
    tokenB = b.token;
    userB = b.userId;
  });

  tearDown(() async {
    await app.close();
    if (storage.existsSync()) storage.deleteSync(recursive: true);
  });

  test('in-flight newly uploaded blob inside grace period is never swept',
      () async {
    final ref = await _upload(app, tokenA, Uint8List.fromList(List.filled(60, 1)));
    final file = _blobFile(storage, userA, ref);
    expect(file.existsSync(), isTrue);

    // Advance just short of the grace period boundary.
    now = now.add(grace - const Duration(seconds: 5));
    final result = await app.attachments.sweepUserOrphans(userA);
    expect(result.deletedFiles, 0);
    expect(result.reclaimedBytes, 0);
    expect(file.existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 60);
  });

  test('expired unreferenced blob is reclaimed and quota is freed on disk',
      () async {
    final ref = await _upload(app, tokenA, Uint8List.fromList(List.filled(60, 2)));
    final file = _blobFile(storage, userA, ref);

    // Advance past the grace period without pushing any attachment record.
    now = now.add(grace + const Duration(seconds: 5));
    final result = await app.attachments.sweepUserOrphans(userA);
    expect(result.deletedFiles, 1);
    expect(result.reclaimedBytes, 60);
    expect(file.existsSync(), isFalse);
    expect(_dirBytes(storage, userA), 0);

    // Full quota is now available again.
    final ref2 =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(100, 3)));
    expect(_blobFile(storage, userA, ref2).existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 100);
  });

  test('stale .tmp staging file past grace period is also reclaimed', () async {
    final userDir = Directory('${storage.path}/$userA')
      ..createSync(recursive: true);
    final staleTmp = File('${userDir.path}/leftover.tmp')
      ..writeAsBytesSync(List.filled(45, 9), flush: true);
    staleTmp.setLastModifiedSync(now.subtract(grace + const Duration(minutes: 2)));

    final freshTmp = File('${userDir.path}/inflight.tmp')
      ..writeAsBytesSync(List.filled(20, 8), flush: true);
    freshTmp.setLastModifiedSync(now);

    final result = await app.attachments.sweepUserOrphans(userA);
    expect(result.deletedFiles, 1);
    expect(result.reclaimedBytes, 45);
    expect(staleTmp.existsSync(), isFalse);
    expect(freshTmp.existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 20);
  });

  test('active referenced blob is never deleted even after grace period',
      () async {
    final activeRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 4)));
    final orphanRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(30, 5)));

    await _pushOps(app, tokenA, [
      {
        'opId': 'op-att-active-1',
        'op': 'upsert',
        'recordId': 'att-active-1',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'keep.bin',
          'fileSize': 40,
          'serverFileRef': activeRef,
        },
      },
    ]);

    now = now.add(grace + const Duration(hours: 2));
    final result = await app.attachments.sweepUserOrphans(userA);
    expect(result.deletedFiles, 1);
    expect(result.reclaimedBytes, 30);
    expect(_blobFile(storage, userA, activeRef).existsSync(), isTrue);
    expect(_blobFile(storage, userA, orphanRef).existsSync(), isFalse);
    expect(_dirBytes(storage, userA), 40);

    final dl = await _request(
      app.handler,
      'GET',
      '/attachments/$activeRef',
      token: tokenA,
    );
    expect(dl.statusCode, 200);
    expect(await dl.read().expand((c) => c).toList(), List.filled(40, 4));
  });

  test('sync push delete releases unreferenced blob and keeps shared blob',
      () async {
    final soloRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 1)));
    final sharedRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(50, 2)));

    await _pushOps(app, tokenA, [
      {
        'opId': 'op-solo-create',
        'op': 'upsert',
        'recordId': 'att-solo',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'solo.bin',
          'fileSize': 40,
          'serverFileRef': soloRef,
        },
      },
      {
        'opId': 'op-shared-1',
        'op': 'upsert',
        'recordId': 'att-shared-1',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'shared1.bin',
          'fileSize': 50,
          'serverFileRef': sharedRef,
        },
      },
      {
        'opId': 'op-shared-2',
        'op': 'upsert',
        'recordId': 'att-shared-2',
        'type': 'attachment',
        'fields': {
          'parentType': 'event',
          'parentSyncId': 'event-1',
          'fileName': 'shared2.bin',
          'fileSize': 50,
          'serverFileRef': sharedRef,
        },
      },
    ]);
    expect(_dirBytes(storage, userA), 90);

    // Delete solo attachment and one of the two shared references.
    final delResults = await _pushOps(app, tokenA, [
      {
        'opId': 'op-solo-del',
        'op': 'delete',
        'recordId': 'att-solo',
        'type': 'attachment',
      },
      {
        'opId': 'op-shared-1-del',
        'op': 'delete',
        'recordId': 'att-shared-1',
        'type': 'attachment',
      },
    ]);
    expect(delResults.every((r) => r['status'] == 'applied'), isTrue);
    expect(_blobFile(storage, userA, soloRef).existsSync(), isFalse);
    expect(
      _blobFile(storage, userA, sharedRef).existsSync(),
      isTrue,
      reason: 'att-shared-2 still references sharedRef',
    );
    expect(_dirBytes(storage, userA), 50);

    // Deleting the last active reference releases sharedRef immediately.
    final lastDel = await _pushOps(app, tokenA, [
      {
        'opId': 'op-shared-2-del',
        'op': 'delete',
        'recordId': 'att-shared-2',
        'type': 'attachment',
      },
    ]);
    expect(lastDel.single['status'], 'applied');
    expect(_blobFile(storage, userA, sharedRef).existsSync(), isFalse);
    expect(_dirBytes(storage, userA), 0);
  });

  test('sync push overwriting serverFileRef releases replaced unreferenced blob',
      () async {
    final oldRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 6)));
    final newRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(30, 7)));

    await _pushOps(app, tokenA, [
      {
        'opId': 'op-att-ow-1',
        'op': 'upsert',
        'recordId': 'att-ow',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'v1.bin',
          'fileSize': 40,
          'serverFileRef': oldRef,
        },
      },
    ]);
    expect(_dirBytes(storage, userA), 70);

    // Metadata-only update must NOT release oldRef.
    await _pushOps(app, tokenA, [
      {
        'opId': 'op-att-ow-rename',
        'op': 'upsert',
        'recordId': 'att-ow',
        'type': 'attachment',
        'fields': {'fileName': 'v1-renamed.bin'},
      },
    ]);
    expect(_blobFile(storage, userA, oldRef).existsSync(), isTrue);

    // Replacing serverFileRef releases oldRef immediately.
    await _pushOps(app, tokenA, [
      {
        'opId': 'op-att-ow-replace',
        'op': 'upsert',
        'recordId': 'att-ow',
        'type': 'attachment',
        'fields': {'serverFileRef': newRef, 'fileSize': 30},
      },
    ]);
    expect(_blobFile(storage, userA, oldRef).existsSync(), isFalse);
    expect(_blobFile(storage, userA, newRef).existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 30);
  });

  test('sync push batch moving ref to another record preserves the blob',
      () async {
    final ref =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(35, 3)));
    await _pushOps(app, tokenA, [
      {
        'opId': 'op-move-init',
        'op': 'upsert',
        'recordId': 'att-src',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'move.bin',
          'fileSize': 35,
          'serverFileRef': ref,
        },
      },
    ]);

    // Same push deletes att-src and binds ref to att-dst.
    await _pushOps(app, tokenA, [
      {
        'opId': 'op-move-del',
        'op': 'delete',
        'recordId': 'att-src',
        'type': 'attachment',
      },
      {
        'opId': 'op-move-dst',
        'op': 'upsert',
        'recordId': 'att-dst',
        'type': 'attachment',
        'fields': {
          'parentType': 'event',
          'parentSyncId': 'event-1',
          'fileName': 'move.bin',
          'fileSize': 35,
          'serverFileRef': ref,
        },
      },
    ]);
    expect(_blobFile(storage, userA, ref).existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 35);
  });

  test('over-quota upload auto-sweeps expired orphans and succeeds', () async {
    final activeRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 1)));
    final orphanRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(60, 2)));
    await _pushOps(app, tokenA, [
      {
        'opId': 'op-quota-active',
        'op': 'upsert',
        'recordId': 'att-quota-active',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'active.bin',
          'fileSize': 40,
          'serverFileRef': activeRef,
        },
      },
    ]);
    expect(_dirBytes(storage, userA), 100);

    // While orphan is still inside grace period, over-quota upload fails 413.
    final tooEarly = await _request(
      app.handler,
      'POST',
      '/attachments/upload',
      token: tokenA,
      bytes: Uint8List.fromList(List.filled(50, 3)),
    );
    expect(tooEarly.statusCode, 413);
    expect(_blobFile(storage, userA, orphanRef).existsSync(), isTrue);

    // Once orphan ages past grace period, upload auto-sweeps it and succeeds.
    now = now.add(grace + const Duration(seconds: 10));
    final newRef =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(50, 4)));
    expect(_blobFile(storage, userA, orphanRef).existsSync(), isFalse);
    expect(_blobFile(storage, userA, activeRef).existsSync(), isTrue);
    expect(_blobFile(storage, userA, newRef).existsSync(), isTrue);
    expect(_dirBytes(storage, userA), 90);
  });

  test('global sweepAllUsers reclaims expired orphans across accounts only',
      () async {
    final orphanA =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(30, 1)));
    final activeA =
        await _upload(app, tokenA, Uint8List.fromList(List.filled(20, 2)));
    final orphanB =
        await _upload(app, tokenB, Uint8List.fromList(List.filled(25, 3)));

    await _pushOps(app, tokenA, [
      {
        'opId': 'op-global-a',
        'op': 'upsert',
        'recordId': 'att-global-a',
        'type': 'attachment',
        'fields': {
          'parentType': 'todo',
          'parentSyncId': 'todo-1',
          'fileName': 'a.bin',
          'fileSize': 20,
          'serverFileRef': activeA,
        },
      },
    ]);

    now = now.add(grace + const Duration(seconds: 1));
    final result = await app.attachments.sweepAllUsers();
    expect(result.deletedFiles, 2);
    expect(result.reclaimedBytes, 55);
    expect(_blobFile(storage, userA, orphanA).existsSync(), isFalse);
    expect(_blobFile(storage, userA, activeA).existsSync(), isTrue);
    expect(_blobFile(storage, userB, orphanB).existsSync(), isFalse);
    expect(_dirBytes(storage, userA), 20);
    expect(_dirBytes(storage, userB), 0);
  });

  test('periodic sweep runs on serve() and cancels cleanly on close()',
      () async {
    final timedStorage =
        Directory.systemTemp.createTempSync('dayspark_att_gc_timer_test');
    final timedApp = AppServer(
      Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        attachmentDir: timedStorage.path,
        maxUserAttachmentBytes: 100,
        attachmentOrphanGracePeriod: const Duration(milliseconds: 20),
        attachmentOrphanSweepInterval: const Duration(milliseconds: 40),
        allowOpenRegister: true,
      ),
    );
    try {
      final account = await _register(timedApp, 'timer@example.com');
      final ref = await _upload(
        timedApp,
        account.token,
        Uint8List.fromList(List.filled(25, 5)),
      );
      final file = _blobFile(timedStorage, account.userId, ref);
      file.setLastModifiedSync(
        DateTime.now().toUtc().subtract(const Duration(seconds: 1)),
      );

      final httpServer = await timedApp.serve();
      try {
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (file.existsSync() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(file.existsSync(), isFalse);
        expect(_dirBytes(timedStorage, account.userId), 0);
      } finally {
        await httpServer.close(force: true);
      }
    } finally {
      await timedApp.close();
      if (timedStorage.existsSync()) timedStorage.deleteSync(recursive: true);
    }
  });

  test(
    'concurrent releaseUnreferenced cannot race between sync push delete and re-bind',
    () async {
      final ref =
          await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 11)));
      final file = _blobFile(storage, userA, ref);
      await _pushOps(app, tokenA, [
        {
          'opId': 'op-race-bind-init',
          'op': 'upsert',
          'recordId': 'att-race-src',
          'type': 'attachment',
          'fields': {
            'parentType': 'todo',
            'parentSyncId': 'todo-1',
            'fileName': 'race.bin',
            'fileSize': 40,
            'serverFileRef': ref,
          },
        },
      ]);

      final lockReady = Completer<void>();
      final releaseLock = Completer<void>();
      final lockHold = app.attachments.withUserLock(userA, () async {
        lockReady.complete();
        await releaseLock.future;
      });
      await lockReady.future;

      var pushCompleted = false;
      var releaseCompleted = false;
      final pushFuture = _pushOps(app, tokenA, [
        {
          'opId': 'op-race-del',
          'op': 'delete',
          'recordId': 'att-race-src',
          'type': 'attachment',
        },
        {
          'opId': 'op-race-rebind',
          'op': 'upsert',
          'recordId': 'att-race-dst',
          'type': 'attachment',
          'fields': {
            'parentType': 'event',
            'parentSyncId': 'event-1',
            'fileName': 'race.bin',
            'fileSize': 40,
            'serverFileRef': ref,
          },
        },
      ]).then((res) {
        pushCompleted = true;
        return res;
      });
      final releaseFuture =
          app.attachments.releaseUnreferenced(userA, [ref]).then((res) {
        releaseCompleted = true;
        return res;
      });

      // Both the attachment sync push and release must serialize on the same
      // per-user mutex rather than interleaving query + delete.
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(pushCompleted, isFalse);
      expect(releaseCompleted, isFalse);

      releaseLock.complete();
      await lockHold;
      final pushResults = await pushFuture;
      final releaseResult = await releaseFuture;

      expect(pushResults.every((r) => r['status'] == 'applied'), isTrue);
      expect(releaseResult.deletedFiles, 0);
      expect(file.existsSync(), isTrue);
      expect(_dirBytes(storage, userA), 40);

      final dl = await _request(
        app.handler,
        'GET',
        '/attachments/$ref',
        token: tokenA,
      );
      expect(dl.statusCode, 200);
      expect(await dl.read().expand((c) => c).toList(), List.filled(40, 11));
    },
  );

  test(
    'sweepUserOrphans interleaved with concurrent sync push binding preserves valid blob',
    () async {
      final activeRef =
          await _upload(app, tokenA, Uint8List.fromList(List.filled(40, 21)));
      final orphanRef =
          await _upload(app, tokenA, Uint8List.fromList(List.filled(30, 22)));
      final activeFile = _blobFile(storage, userA, activeRef);
      final orphanFile = _blobFile(storage, userA, orphanRef);

      await _pushOps(app, tokenA, [
        {
          'opId': 'op-sweep-bind-init',
          'op': 'upsert',
          'recordId': 'att-sweep-src',
          'type': 'attachment',
          'fields': {
            'parentType': 'todo',
            'parentSyncId': 'todo-1',
            'fileName': 'keep.bin',
            'fileSize': 40,
            'serverFileRef': activeRef,
          },
        },
      ]);

      // Age both blobs past the grace period so sweepUserOrphans will inspect
      // active references for both.
      now = now.add(grace + const Duration(hours: 2));

      final lockReady = Completer<void>();
      final releaseLock = Completer<void>();
      final lockHold = app.attachments.withUserLock(userA, () async {
        lockReady.complete();
        await releaseLock.future;
      });
      await lockReady.future;

      var pushCompleted = false;
      var sweepCompleted = false;
      final pushFuture = _pushOps(app, tokenA, [
        {
          'opId': 'op-sweep-move-del',
          'op': 'delete',
          'recordId': 'att-sweep-src',
          'type': 'attachment',
        },
        {
          'opId': 'op-sweep-move-dst',
          'op': 'upsert',
          'recordId': 'att-sweep-dst',
          'type': 'attachment',
          'fields': {
            'parentType': 'event',
            'parentSyncId': 'event-1',
            'fileName': 'keep.bin',
            'fileSize': 40,
            'serverFileRef': activeRef,
          },
        },
      ]).then((res) {
        pushCompleted = true;
        return res;
      });
      final sweepFuture = app.attachments.sweepUserOrphans(userA).then((res) {
        sweepCompleted = true;
        return res;
      });

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(pushCompleted, isFalse);
      expect(sweepCompleted, isFalse);

      releaseLock.complete();
      await lockHold;
      final pushResults = await pushFuture;
      final sweepResult = await sweepFuture;

      expect(pushResults.every((r) => r['status'] == 'applied'), isTrue);
      expect(sweepResult.deletedFiles, 1);
      expect(sweepResult.reclaimedBytes, 30);
      expect(activeFile.existsSync(), isTrue);
      expect(orphanFile.existsSync(), isFalse);
      expect(_dirBytes(storage, userA), 40);

      final dl = await _request(
        app.handler,
        'GET',
        '/attachments/$activeRef',
        token: tokenA,
      );
      expect(dl.statusCode, 200);
      expect(await dl.read().expand((c) => c).toList(), List.filled(40, 21));
    },
  );
}
