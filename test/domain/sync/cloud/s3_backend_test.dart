import 'dart:convert';
import 'dart:io';

import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_backend.dart';
import 'package:dayspark/domain/sync/cloud/s3_backend.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal S3-compatible HTTP server supporting bucket HEAD, ListObjectsV2,
/// GET/HEAD/PUT/DELETE with ETag / If-Match / If-None-Match semantics.
class _FakeS3Server {
  _FakeS3Server(this.server);

  final HttpServer server;
  final Set<String> buckets = {'dayspark-test'};
  final Map<String, ({String body, String etag})> objects = {};
  final List<({String method, Uri uri, Map<String, String> headers})> requests =
      [];
  int etagCounter = 0;
  bool exposeEtag = true;
  bool etagOnHeadOnly = false;
  bool ignoreConditionalHeaders = false;
  bool return409InsteadOf412 = false;
  bool bucketDenied = false;

  String get endpoint => 'http://127.0.0.1:${server.port}';

  static Future<_FakeS3Server> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final s3 = _FakeS3Server(server);
    server.listen(s3._handle);
    return s3;
  }

  Future<void> close() => server.close(force: true);

  (String bucket, String key) _splitPath(String rawPath) {
    final segments = rawPath.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return ('', '');
    final bucket = segments.first;
    final key = segments.skip(1).join('/');
    return (bucket, key);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final flatHeaders = <String, String>{};
    request.headers.forEach((name, values) {
      flatHeaders[name.toLowerCase()] = values.join(',');
    });
    requests.add((
      method: request.method,
      uri: request.uri,
      headers: flatHeaders,
    ));

    final (bucket, key) = _splitPath(request.uri.path);
    if (!buckets.contains(bucket)) {
      response.statusCode = 404;
      response.headers.set('content-type', 'application/xml');
      response.write(
        '<Error><Code>NoSuchBucket</Code><Message>Bucket not found</Message></Error>',
      );
      await response.close();
      return;
    }
    if (bucketDenied) {
      response.statusCode = 403;
      response.headers.set('content-type', 'application/xml');
      response.write('<Error><Code>AccessDenied</Code></Error>');
      await response.close();
      return;
    }

    final objectPath = '$bucket/$key';

    // Bucket-level operations
    if (key.isEmpty) {
      if (request.method == 'HEAD') {
        response.statusCode = 200;
      } else if (request.method == 'GET' &&
          request.uri.queryParameters['list-type'] == '2') {
        final prefix = request.uri.queryParameters['prefix'] ?? '';
        final delimiter = request.uri.queryParameters['delimiter'] ?? '';
        final dirs = <String>{};
        final files = <({String key, String etag})>[];
        for (final entry in objects.entries) {
          if (!entry.key.startsWith('$bucket/')) continue;
          final k = entry.key.substring(bucket.length + 1);
          if (!k.startsWith(prefix)) continue;
          final rest = k.substring(prefix.length);
          if (delimiter.isNotEmpty && rest.contains(delimiter)) {
            final idx = rest.indexOf(delimiter);
            dirs.add('$prefix${rest.substring(0, idx + delimiter.length)}');
          } else {
            files.add((key: k, etag: entry.value.etag));
          }
        }
        final buf = StringBuffer(
          '<?xml version="1.0" encoding="UTF-8"?>'
          '<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">',
        );
        for (final f in files) {
          final escapedKey = _escapeXml(f.key);
          final escapedEtag = _escapeXml(f.etag);
          buf.write(
            '<Contents><Key>$escapedKey</Key><ETag>$escapedEtag</ETag></Contents>',
          );
        }
        for (final d in dirs) {
          buf.write(
            '<CommonPrefixes><Prefix>${_escapeXml(d)}</Prefix></CommonPrefixes>',
          );
        }
        buf.write('</ListBucketResult>');
        response.statusCode = 200;
        response.headers.set('content-type', 'application/xml');
        response.write(buf.toString());
      } else {
        response.statusCode = 405;
      }
      await response.close();
      return;
    }

    // Object-level operations
    switch (request.method) {
      case 'HEAD':
        final obj = objects[objectPath];
        if (obj == null) {
          response.statusCode = 404;
        } else {
          response.statusCode = 200;
          if (exposeEtag) response.headers.set('etag', obj.etag);
        }
      case 'GET':
        final obj = objects[objectPath];
        if (obj == null) {
          response.statusCode = 404;
          response.headers.set('content-type', 'application/xml');
          response.write(
            '<Error><Code>NoSuchKey</Code><Message>Not found</Message></Error>',
          );
        } else {
          response.statusCode = 200;
          if (exposeEtag) response.headers.set('etag', obj.etag);
          response.write(obj.body);
        }
      case 'PUT':
        final body = await utf8.decoder.bind(request).join();
        final existing = objects[objectPath];
        final ifMatch = request.headers.value('if-match');
        final ifNone = request.headers.value('if-none-match');
        final conflictStatus = return409InsteadOf412 ? 409 : 412;
        if (!ignoreConditionalHeaders && ifNone == '*' && existing != null) {
          response.statusCode = conflictStatus;
        } else if (!ignoreConditionalHeaders &&
            ifMatch != null &&
            (existing == null || existing.etag != ifMatch)) {
          response.statusCode = conflictStatus;
        } else {
          final etag = '"etag-${++etagCounter}"';
          objects[objectPath] = (body: body, etag: etag);
          response.statusCode = 200;
          if (!etagOnHeadOnly) response.headers.set('etag', etag);
        }
      case 'DELETE':
        final existing = objects[objectPath];
        final ifMatch = request.headers.value('if-match');
        if (existing == null) {
          response.statusCode = 404;
        } else if (!ignoreConditionalHeaders &&
            ifMatch != null &&
            existing.etag != ifMatch) {
          response.statusCode = return409InsteadOf412 ? 409 : 412;
        } else {
          objects.remove(objectPath);
          response.statusCode = 204;
        }
      default:
        response.statusCode = 405;
    }
    await response.close();
  }

  String _escapeXml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeS3Server s3;

  setUp(() async {
    // TestWidgetsFlutterBinding installs a mock HttpOverrides that returns 400
    // for real HTTP calls; restore the real dart:io client for the local stub.
    HttpOverrides.global = null;
    s3 = await _FakeS3Server.start();
  });

  tearDown(() async {
    await s3.close();
  });

  CloudS3Config makeConfig({
    String bucket = 'dayspark-test',
    String pathPrefix = '',
    String? passphrase,
    bool forcePathStyle = true,
  }) => CloudS3Config(
    endpoint: s3.endpoint,
    region: 'us-east-1',
    bucket: bucket,
    accessKey: 'test-access-key',
    secretKey: 'test-secret-key',
    pathPrefix: pathPrefix,
    passphrase: passphrase,
    forcePathStyle: forcePathStyle,
  );

  group('CloudS3Config', () {
    test('normalizes prefix and computes path-style & virtual-hosted URIs', () {
      final pathStyle = makeConfig(pathPrefix: '/apps/notes/');
      expect(pathStyle.objectKey, 'apps/notes/dayspark/state.json');
      expect(pathStyle.parentPrefix, 'apps/notes/dayspark/');
      expect(
        pathStyle.documentUri.toString(),
        '${s3.endpoint}/dayspark-test/apps/notes/dayspark/state.json',
      );

      final vhost = const CloudS3Config(
        endpoint: 'https://s3.example.com/',
        region: 'ap-east-1',
        bucket: 'my-bucket',
        accessKey: 'ak',
        secretKey: 'sk',
        pathPrefix: 'team',
        forcePathStyle: false,
      );
      expect(
        vhost.documentUri.toString(),
        'https://my-bucket.s3.example.com/team/dayspark/state.json',
      );
      expect(vhost.isComplete, isTrue);
    });

    test('toString never leaks accessKey, secretKey, or passphrase', () {
      final config = makeConfig(passphrase: 'super-secret-passphrase');
      final text = config.toString();
      expect(text, isNot(contains('test-access-key')));
      expect(text, isNot(contains('test-secret-key')));
      expect(text, isNot(contains('super-secret-passphrase')));
      expect(text, contains('encrypted: true'));
      expect(text, contains('hasCredentials: true'));
    });

    test('PrefsCloudS3ConfigStore keeps keys and passphrase in secure storage only', () async {
      final secure = <String, String>{};
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, dynamic>();
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secure[key];
              case 'write':
                secure[key!] = args['value'] as String;
                return null;
              case 'delete':
                secure.remove(key);
                return null;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PrefsCloudS3ConfigStore(prefs);
      await store.save(makeConfig(pathPrefix: 'sync/', passphrase: 'my-pass'));

      // Non-secret fields live in SharedPreferences.
      expect(prefs.getString('cloud_s3_endpoint'), s3.endpoint);
      expect(prefs.getString('cloud_s3_bucket'), 'dayspark-test');
      expect(prefs.getString('cloud_s3_path_prefix'), 'sync');

      // Credentials and passphrase live ONLY in secure storage.
      expect(prefs.getString('cloud_s3_access_key'), isNull);
      expect(prefs.getString('cloud_s3_secret_key'), isNull);
      expect(prefs.getString('cloud_s3_passphrase'), isNull);
      expect(secure['cloud_s3_access_key'], 'test-access-key');
      expect(secure['cloud_s3_secret_key'], 'test-secret-key');
      expect(secure['cloud_s3_passphrase'], 'my-pass');

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.accessKey, 'test-access-key');
      expect(loaded.secretKey, 'test-secret-key');
      expect(loaded.passphrase, 'my-pass');
      expect(loaded.pathPrefix, 'sync');

      await store.clear();
      expect(await store.load(), isNull);
      expect(secure, isEmpty);
    });

    test('PrefsCloudS3ConfigStore persists forcePathStyle=false, defaults missing to true, and clears it', () async {
      final secure = <String, String>{};
      const channel = MethodChannel(
        'plugins.it_nomads.com/flutter_secure_storage',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = (call.arguments as Map).cast<String, dynamic>();
            final key = args['key'] as String?;
            switch (call.method) {
              case 'read':
                return key == null ? null : secure[key];
              case 'write':
                secure[key!] = args['value'] as String;
                return null;
              case 'delete':
                secure.remove(key);
                return null;
              default:
                return null;
            }
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PrefsCloudS3ConfigStore(prefs);

      await store.save(makeConfig(forcePathStyle: false));
      expect(prefs.getBool('cloud_s3_force_path_style'), isFalse);
      final loadedFalse = await store.load();
      expect(loadedFalse!.forcePathStyle, isFalse);

      // Missing key falls back to true for backward compatibility.
      await prefs.remove('cloud_s3_force_path_style');
      final loadedDefault = await store.load();
      expect(loadedDefault!.forcePathStyle, isTrue);

      await store.save(makeConfig(forcePathStyle: false));
      await store.clear();
      expect(prefs.getBool('cloud_s3_force_path_style'), isNull);
      expect(await store.load(), isNull);
    });
  });

  group('S3Backend', () {
    test('missing object reads as null, missing bucket throws', () async {
      final ok = S3Backend(config: makeConfig());
      expect(await ok.read(), isNull);

      final missingBucket = S3Backend(config: makeConfig(bucket: 'no-such'));
      expect(
        () => missingBucket.read(),
        throwsA(
          isA<CloudBackendException>().having((e) => e.statusCode, 'code', 404),
        ),
      );
    });

    test('write creates object with SigV4 headers and returns ETag', () async {
      final backend = S3Backend(config: makeConfig());
      await backend.ensureReady();
      final etag = await backend.write(body: '{"a":1}', ifMatch: null);

      expect(etag, '"etag-1"');
      final putReq = s3.requests.lastWhere((r) => r.method == 'PUT');
      expect(putReq.headers['authorization'], startsWith('AWS4-HMAC-SHA256 '));
      expect(putReq.headers['x-amz-date'], isNotEmpty);
      expect(putReq.headers['x-amz-content-sha256'], isNotEmpty);
      expect(putReq.headers['if-none-match'], '*');

      final snap = await backend.read();
      expect(snap!.body, '{"a":1}');
      expect(snap.etag, '"etag-1"');
    });

    test('direct conditional write refuses overwrite & stale ETag (412 and 409)', () async {
      final backend = S3Backend(
        config: makeConfig(),
        verifyEtagBeforeWrite: false,
      );
      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: 'peer',
        etag: '"etag-9"',
      );

      await expectLater(
        () => backend.write(body: 'mine', ifMatch: null),
        throwsA(isA<CloudPreconditionFailed>()),
      );
      await expectLater(
        () => backend.write(body: 'mine', ifMatch: '"etag-1"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );

      s3.return409InsteadOf412 = true;
      await expectLater(
        () => backend.write(body: 'mine', ifMatch: '"etag-1"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );
      expect(s3.objects['dayspark-test/dayspark/state.json']!.body, 'peer');

      final updated = await backend.write(body: 'merged', ifMatch: '"etag-9"');
      expect(updated, '"etag-1"');
      expect(s3.objects['dayspark-test/dayspark/state.json']!.body, 'merged');
    });

    test('pre-write HEAD ETag check protects against servers ignoring conditional headers', () async {
      s3.ignoreConditionalHeaders = true;
      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: 'peer',
        etag: '"etag-9"',
      );
      final backend = S3Backend(
        config: makeConfig(),
        verifyEtagBeforeWrite: true,
      );

      await expectLater(
        () => backend.write(body: 'blind-create', ifMatch: null),
        throwsA(isA<CloudPreconditionFailed>()),
      );
      await expectLater(
        () => backend.write(body: 'stale-write', ifMatch: '"etag-1"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );
      expect(s3.objects['dayspark-test/dayspark/state.json']!.body, 'peer');

      final etag = await backend.write(body: 'safe-write', ifMatch: '"etag-9"');
      expect(etag, '"etag-1"');
      expect(
        s3.objects['dayspark-test/dayspark/state.json']!.body,
        'safe-write',
      );
    });

    test('falls back to HEAD ETag when PUT omits header, rejects missing ETag on read', () async {
      s3.etagOnHeadOnly = true;
      final backend = S3Backend(config: makeConfig());
      expect(await backend.write(body: 'x', ifMatch: null), '"etag-1"');

      s3.exposeEtag = false;
      expect(
        () => backend.read(),
        throwsA(isA<CloudBackendException>()),
      );
    });

    test('list parses ListObjectsV2 Contents and CommonPrefixes with XML escaping', () async {
      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: '{}',
        etag: '"v3"',
      );
      s3.objects['dayspark-test/dayspark/a&b.json'] = (
        body: '{}',
        etag: '"v4"',
      );
      s3.objects['dayspark-test/dayspark/sub/item.json'] = (
        body: '{}',
        etag: '"v5"',
      );

      final entries = await S3Backend(config: makeConfig()).list();
      expect(
        entries.any((e) => e.isDirectory && e.path == 'dayspark/sub/'),
        isTrue,
      );
      expect(
        entries.any((e) => !e.isDirectory && e.path == 'dayspark/state.json' && e.etag == '"v3"'),
        isTrue,
      );
      expect(
        entries.any((e) => !e.isDirectory && e.path == 'dayspark/a&b.json'),
        isTrue,
      );
    });

    test('delete honors If-Match and treats missing object as success', () async {
      final backend = S3Backend(config: makeConfig());
      await backend.delete();

      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: '{}',
        etag: '"v5"',
      );
      await expectLater(
        () => backend.delete(ifMatch: '"v4"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );
      expect(s3.objects['dayspark-test/dayspark/state.json'], isNotNull);

      await backend.delete(ifMatch: '"v5"');
      expect(s3.objects['dayspark-test/dayspark/state.json'], isNull);
    });

    test('ensureReady surfaces 404/403 without leaking secrets', () async {
      final missing = S3Backend(config: makeConfig(bucket: 'missing'));
      await expectLater(
        () => missing.ensureReady(),
        throwsA(
          isA<CloudBackendException>()
              .having((e) => e.statusCode, 'code', 404)
              .having(
                (e) => e.message,
                'msg',
                isNot(contains('test-secret-key')),
              ),
        ),
      );

      s3.bucketDenied = true;
      final denied = S3Backend(config: makeConfig());
      await expectLater(
        () => denied.ensureReady(),
        throwsA(
          isA<CloudBackendException>().having((e) => e.statusCode, 'code', 403),
        ),
      );
    });

    test('testConnection reports absent, plaintext, and encrypted docs', () async {
      final backend = S3Backend(config: makeConfig());
      final empty = await backend.testConnection();
      expect(empty.documentExists, isFalse);
      expect(empty.documentEncrypted, isFalse);

      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: '{"format":"dayspark.cloud.v1"}',
        etag: '"v1"',
      );
      final plain = await backend.testConnection();
      expect(plain.documentExists, isTrue);
      expect(plain.documentEncrypted, isFalse);
      expect(plain.etag, '"v1"');

      final cipher = CloudStateCipher.fromPassphrase('pw', iterations: 1000);
      s3.objects['dayspark-test/dayspark/state.json'] = (
        body: cipher.encrypt('{}'),
        etag: '"v2"',
      );
      final enc = await backend.testConnection();
      expect(enc.documentExists, isTrue);
      expect(enc.documentEncrypted, isTrue);
      expect(enc.etag, '"v2"');
    });
  });
}
