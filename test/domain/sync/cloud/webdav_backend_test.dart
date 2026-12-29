import 'dart:convert';
import 'dart:io';

import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_backend.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/domain/sync/cloud/webdav_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal WebDAV: PROPFIND/GET/HEAD/PUT/DELETE/MKCOL with RFC 4918
/// conditional-write semantics.
class _FakeDav {
  _FakeDav(this.server);

  final HttpServer server;
  final Map<String, ({String body, String etag})> files = {};
  final List<String> mkcolPaths = [];
  final List<String> methods = [];
  int etagCounter = 0;
  String? lastAuthorization;
  String? lastIfMatch;
  bool etagOnHeadOnly = false;
  bool exposeEtag = true;
  int mkcolStatus = 405;
  int? headStatusOverride;

  String get baseUrl => 'http://127.0.0.1:${server.port}';

  static Future<_FakeDav> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dav = _FakeDav(server);
    server.listen(dav._handle);
    return dav;
  }

  Future<void> close() => server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    methods.add(request.method);
    lastAuthorization = request.headers.value('authorization');
    final path = request.uri.path;
    switch (request.method) {
      case 'MKCOL':
        mkcolPaths.add(path);
        response.statusCode = mkcolStatus;
      case 'PROPFIND':
        response.statusCode = 207;
        response.headers.set('content-type', 'application/xml; charset=utf-8');
        final buf = StringBuffer(
          '<?xml version="1.0" encoding="utf-8"?>'
          '<d:multistatus xmlns:d="DAV:">',
        );
        buf.write(
          '<d:response><d:href>$path</d:href>'
          '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
          '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
        );
        for (final entry in files.entries) {
          if (entry.key.startsWith(path)) {
            buf.write(
              '<d:response><d:href>${entry.key}</d:href>'
              '<d:propstat><d:prop><d:resourcetype/>'
              '<d:getetag>${entry.value.etag}</d:getetag>'
              '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
            );
          }
        }
        buf.write('</d:multistatus>');
        response.write(buf.toString());
      case 'GET':
        final file = files[path];
        if (file == null) {
          response.statusCode = 404;
        } else {
          response.statusCode = 200;
          if (exposeEtag) response.headers.set('etag', file.etag);
          response.write(file.body);
        }
      case 'HEAD':
        final overrideStatus = headStatusOverride;
        final file = files[path];
        if (overrideStatus != null) {
          response.statusCode = overrideStatus;
        } else if (file == null) {
          response.statusCode = 404;
        } else {
          response.statusCode = 200;
          if (exposeEtag) response.headers.set('etag', file.etag);
        }
      case 'PUT':
        final body = await utf8.decoder.bind(request).join();
        final ifMatch = request.headers.value('if-match');
        lastIfMatch = ifMatch;
        final ifNone = request.headers.value('if-none-match');
        final existing = files[path];
        if (ifNone == '*' && existing != null) {
          response.statusCode = 412;
        } else if (ifMatch != null &&
            (existing == null ||
                ifMatch.startsWith('W/') ||
                ifMatch.startsWith('w/') ||
                existing.etag != ifMatch)) {
          response.statusCode = 412;
        } else {
          final etag = 'v${++etagCounter}';
          files[path] = (body: body, etag: etag);
          response.statusCode = 201;
          if (!etagOnHeadOnly) response.headers.set('etag', etag);
        }
      case 'DELETE':
        final existing = files[path];
        final ifMatch = request.headers.value('if-match');
        lastIfMatch = ifMatch;
        if (existing == null) {
          response.statusCode = 404;
        } else if (ifMatch != null &&
            (ifMatch.startsWith('W/') ||
                ifMatch.startsWith('w/') ||
                existing.etag != ifMatch)) {
          response.statusCode = 412;
        } else {
          files.remove(path);
          response.statusCode = 204;
        }
      default:
        response.statusCode = 405;
    }
    await response.close();
  }
}

void main() {
  late _FakeDav dav;

  setUp(() async {
    dav = await _FakeDav.start();
  });

  tearDown(() async {
    await dav.close();
  });

  WebDavBackend backend({
    String documentPath = '/dayspark/state.json',
    Map<String, String> headers = const {},
    String? username,
    String? password,
    Future<void> Function(Duration duration)? delay,
  }) => WebDavBackend(
    baseUrl: dav.baseUrl,
    documentPath: documentPath,
    username: username,
    password: password,
    extraHeaders: headers,
    delay: delay,
  );

  test('a missing document reads as null rather than an error', () async {
    expect(await backend().read(), isNull);
  });

  test('a write creates the document and returns its validator', () async {
    final davBackend = backend();
    await davBackend.ensureReady();
    final etag = await davBackend.write(body: '{"a":1}', ifMatch: null);

    expect(etag, 'v1');
    expect(dav.files['/dayspark/state.json']!.body, '{"a":1}');
    final snapshot = await davBackend.read();
    expect(snapshot!.etag, 'v1');
    expect(snapshot.body, '{"a":1}');
  });

  test('creating over an existing document is refused, not overwritten', () async {
    dav.files['/dayspark/state.json'] = (body: 'peer', etag: 'v9');
    expect(
      () => backend().write(body: 'mine', ifMatch: null),
      throwsA(isA<CloudPreconditionFailed>()),
    );
    expect(dav.files['/dayspark/state.json']!.body, 'peer');
  });

  test('a stale validator is refused, not overwritten', () async {
    dav.files['/dayspark/state.json'] = (body: 'peer', etag: 'v9');
    expect(
      () => backend().write(body: 'mine', ifMatch: 'v1'),
      throwsA(isA<CloudPreconditionFailed>()),
    );
    expect(dav.files['/dayspark/state.json']!.body, 'peer');
  });

  test('a current validator is accepted and rotated', () async {
    dav.files['/dayspark/state.json'] = (body: 'old', etag: 'v0');
    final etag = await backend().write(body: 'new', ifMatch: 'v0');
    expect(etag, 'v1');
    expect(dav.files['/dayspark/state.json']!.body, 'new');
  });

  test('a server that only exposes ETag on HEAD still works', () async {
    dav.etagOnHeadOnly = true;
    expect(await backend().write(body: 'x', ifMatch: null), 'v1');
  });

  test('a server with no ETag at all is rejected: sync would be unsafe', () async {
    dav.exposeEtag = false;
    dav.files['/dayspark/state.json'] = (body: 'x', etag: 'v1');
    expect(
      () => backend().read(),
      throwsA(isA<CloudBackendException>()),
    );
  });

  test('ensureReady creates nested collections in order', () async {
    dav.mkcolStatus = 201;
    await backend(documentPath: '/apps/dayspark/state.json').ensureReady();
    expect(dav.mkcolPaths, ['/apps/', '/apps/dayspark/']);
  });

  test('an existing collection is not an error', () async {
    dav.mkcolStatus = 405;
    await backend().ensureReady();
  });

  test('list parses PROPFIND entries including directory and etag', () async {
    dav.files['/dayspark/state.json'] = (body: '{}', etag: 'v3');
    final entries = await backend().list();
    expect(entries.any((e) => e.isDirectory && e.path == '/dayspark/'), isTrue);
    final file = entries.firstWhere((e) => e.path == '/dayspark/state.json');
    expect(file.etag, 'v3');
    expect(file.isDirectory, isFalse);
  });

  test('delete honors If-Match and treats missing file as success', () async {
    final davBackend = backend();
    await davBackend.delete();
    dav.files['/dayspark/state.json'] = (body: '{}', etag: 'v5');
    expect(
      () => davBackend.delete(ifMatch: 'v4'),
      throwsA(isA<CloudPreconditionFailed>()),
    );
    expect(dav.files['/dayspark/state.json'], isNotNull);
    await davBackend.delete(ifMatch: 'v5');
    expect(dav.files['/dayspark/state.json'], isNull);
  });

  test('testConnection reports absence, plaintext, and encrypted docs', () async {
    final davBackend = backend();
    final empty = await davBackend.testConnection();
    expect(empty.documentExists, isFalse);
    expect(empty.documentEncrypted, isFalse);

    dav.files['/dayspark/state.json'] = (body: '{"format":"dayspark.cloud.v1"}', etag: 'v1');
    final plain = await davBackend.testConnection();
    expect(plain.documentExists, isTrue);
    expect(plain.documentEncrypted, isFalse);
    expect(plain.etag, 'v1');

    final cipher = CloudStateCipher.fromPassphrase('pw', iterations: 1000);
    dav.files['/dayspark/state.json'] = (body: cipher.encrypt('{}'), etag: 'v2');
    final enc = await davBackend.testConnection();
    expect(enc.documentExists, isTrue);
    expect(enc.documentEncrypted, isTrue);
    expect(enc.etag, 'v2');
  });

  test('credentials travel as basic auth', () async {
    await backend(username: 'me', password: 'secret').read();
    expect(
      dav.lastAuthorization,
      'Basic ${base64Encode(utf8.encode('me:secret'))}',
    );
  });

  group('SB-12 path and URL validation', () {
    test('rejects traversal, query, fragment, backslash, and encoded tricks', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = PrefsCloudWebDavConfigStore(prefs);

      const badPaths = [
        '/../secret.json',
        '/dayspark/../state.json',
        '/dayspark/..',
        '/%2e%2e/state.json',
        '/%2E%2E/state.json',
        '/dayspark/state.json?token=abc',
        '/dayspark/state.json#section',
        r'/dayspark\state.json',
        '/dayspark/a%2fb.json',
      ];
      for (final badPath in badPaths) {
        expect(
          () => backend(documentPath: badPath),
          throwsFormatException,
          reason: 'WebDavBackend must reject path: $badPath',
        );
        final config = CloudWebDavConfig(
          baseUrl: dav.baseUrl,
          documentPath: badPath,
        );
        expect(config.isComplete, isFalse, reason: 'isComplete for $badPath');
        await expectLater(
          store.save(config),
          throwsFormatException,
          reason: 'store.save must reject path: $badPath',
        );
      }

      const badBaseUrls = [
        'https://dav.example.com?token=abc',
        'https://dav.example.com/dav#frag',
        'https://dav.example.com/dav/../other',
        'ftp://dav.example.com/dav',
      ];
      for (final badUrl in badBaseUrls) {
        expect(
          () => WebDavBackend(baseUrl: badUrl, documentPath: '/dayspark/state.json'),
          throwsFormatException,
          reason: 'WebDavBackend must reject baseUrl: $badUrl',
        );
        expect(
          CloudWebDavConfig(
            baseUrl: badUrl,
            documentPath: '/dayspark/state.json',
          ).isComplete,
          isFalse,
          reason: 'isComplete for $badUrl',
        );
      }
    });

    test('allows valid nested paths and double-dot filenames', () {
      expect(
        normalizeWebDavDocumentPath('apps/dayspark/my..state.json'),
        '/apps/dayspark/my..state.json',
      );
      expect(
        CloudWebDavConfig(
          baseUrl: dav.baseUrl,
          documentPath: '/apps/dayspark/my..state.json',
        ).isComplete,
        isTrue,
      );
    });
  });

  group('weak ETag conditional request handling', () {
    test('write upgrades matching weak ETag after waiting and succeeds', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (
        body: 'old',
        etag: '"d-663c7ed8e481f"',
      );
      final etag = await backend(
        delay: (d) async => delays.add(d),
      ).write(body: 'new', ifMatch: 'W/"d-663c7ed8e481f"');

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD', 'PUT']);
      expect(dav.lastIfMatch, '"d-663c7ed8e481f"');
      expect(etag, 'v1');
      expect(dav.files['/dayspark/state.json']!.body, 'new');
    });

    test('delete upgrades matching lowercase weak ETag after waiting and succeeds', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (
        body: 'old',
        etag: '"d-663c7ed8e481f"',
      );
      await backend(
        delay: (d) async => delays.add(d),
      ).delete(ifMatch: 'w/"d-663c7ed8e481f"');

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD', 'DELETE']);
      expect(dav.lastIfMatch, '"d-663c7ed8e481f"');
      expect(dav.files['/dayspark/state.json'], isNull);
    });

    test('write throws CloudPreconditionFailed when ETag changes during wait', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (
        body: 'peer',
        etag: '"other-etag"',
      );
      await expectLater(
        () => backend(
          delay: (d) async => delays.add(d),
        ).write(body: 'mine', ifMatch: 'W/"d-663c7ed8e481f"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD']);
      expect(dav.files['/dayspark/state.json']!.body, 'peer');
    });

    test('delete throws CloudPreconditionFailed when ETag changes during wait', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (
        body: 'peer',
        etag: '"other-etag"',
      );
      await expectLater(
        () => backend(
          delay: (d) async => delays.add(d),
        ).delete(ifMatch: 'W/"d-663c7ed8e481f"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD']);
      expect(dav.files['/dayspark/state.json']!.body, 'peer');
    });

    test('write throws CloudPreconditionFailed when remote returns 404 after wait', () async {
      final delays = <Duration>[];
      dav.headStatusOverride = 404;
      await expectLater(
        () => backend(
          delay: (d) async => delays.add(d),
        ).write(body: 'mine', ifMatch: 'W/"d-663c7ed8e481f"'),
        throwsA(isA<CloudPreconditionFailed>()),
      );

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD']);
      expect(dav.files['/dayspark/state.json'], isNull);
    });

    test('write fails cleanly when server still returns weak ETag after wait', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (
        body: 'old',
        etag: 'W/"d-663c7ed8e481f"',
      );
      await expectLater(
        () => backend(
          delay: (d) async => delays.add(d),
        ).write(body: 'new', ifMatch: 'W/"d-663c7ed8e481f"'),
        throwsA(isA<CloudBackendException>()),
      );

      expect(delays, [WebDavBackend.weakEtagWaitDuration]);
      expect(dav.methods, ['HEAD']);
      expect(dav.files['/dayspark/state.json']!.body, 'old');
    });

    test('strong ETag write and delete perform zero delay and no pre-HEAD', () async {
      final delays = <Duration>[];
      dav.files['/dayspark/state.json'] = (body: 'old', etag: '"v0"');
      final davBackend = backend(delay: (d) async => delays.add(d));

      final next = await davBackend.write(body: 'new', ifMatch: '"v0"');
      expect(delays, isEmpty);
      expect(dav.methods, ['PUT']);
      expect(dav.lastIfMatch, '"v0"');

      await davBackend.delete(ifMatch: next);
      expect(delays, isEmpty);
      expect(dav.methods, ['PUT', 'DELETE']);
      expect(dav.files['/dayspark/state.json'], isNull);
    });
  });
}
