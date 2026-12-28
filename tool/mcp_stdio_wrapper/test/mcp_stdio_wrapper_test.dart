import 'dart:convert';
import 'dart:io';

import 'package:mcp_stdio_wrapper/mcp_stdio_wrapper.dart';
import 'package:test/test.dart';

String writeCredentialsFile(Directory dir) {
  final path = '${dir.path}${Platform.pathSeparator}credentials.json';
  File(path).writeAsStringSync(
    jsonEncode(<String, Object?>{
      'server': 'http://localhost:8787',
      'userId': 'user-1',
      'accessToken': 'access-1',
      'refreshToken': 'refresh-1',
    }),
  );
  return path;
}

void main() {
  late List<String> posted;
  late List<String> written;
  late Directory tempDir;

  Future<HttpPostResult> okPoster(String body) async {
    posted.add(body);
    return HttpPostResult(
      200,
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 7,
        'result': <String, Object?>{
          'protocolVersion': '2025-03-26',
          'capabilities': <String, Object?>{},
          'serverInfo': {'name': 'dayspark', 'version': '0.23.0'},
        },
      }),
    );
  }

  Stream<String> stdinLines(List<String> lines) => Stream.fromIterable(lines);

  setUp(() {
    posted = <String>[];
    written = <String>[];
    tempDir = Directory.systemTemp.createTempSync('dayspark_wrapper_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  test('initialize roundtrip proxies one POST and writes one response line',
      () async {
    final request = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 7,
      'method': 'initialize',
      'params': <String, Object?>{'protocolVersion': '2025-03-26'},
    });
    await runBridge(
      lines: stdinLines(<String>[request]),
      writeLine: written.add,
      post: okPoster,
    );
    expect(posted, <String>[request]);
    expect(written, hasLength(1));
    final echoed = jsonDecode(written.single) as Map<String, dynamic>;
    expect(echoed['id'], 7);
    expect(echoed['result']['serverInfo']['name'], 'dayspark');
  });

  test('tools/call roundtrip returns the server response line unchanged',
      () async {
    final request = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 3,
      'method': 'tools/call',
      'params': <String, Object?>{
        'name': 'list_task_occurrences',
        'arguments': {
          'task_id': 'series-1',
          'from': '2035-05-01T00:00:00Z',
          'to': '2035-05-02T00:00:00Z',
        },
      },
    });
    const serverLine =
        '{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"{}"}]}}';
    await runBridge(
      lines: stdinLines(<String>[request]),
      writeLine: written.add,
      post: (String body) async => HttpPostResult(200, serverLine),
    );
    expect(written, <String>[serverLine]);
  });

  test('network failure surfaces JSON-RPC -32002 instead of hanging',
      () async {
    final request = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 11,
      'method': 'ping',
    });
    await runBridge(
      lines: stdinLines(<String>[request]),
      writeLine: written.add,
      post: (String body) async =>
          throw const SocketException('connection refused'),
    );
    expect(written, hasLength(1));
    final echoed = jsonDecode(written.single) as Map<String, dynamic>;
    expect(echoed['id'], 11);
    expect(echoed['error']['code'], -32002);
    expect('${echoed['error']['message']}', contains('connection refused'));
  });

  test('notification without id posts and emits nothing on 202', () async {
    final notification = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });
    var status = 202;
    await runBridge(
      lines: stdinLines(<String>[notification, notification]),
      writeLine: written.add,
      post: (String body) async {
        posted.add(body);
        return HttpPostResult(status, '');
      },
    );
    expect(posted, hasLength(2));
    expect(written, isEmpty);

    // Even a 200-with-body reply to a notification stays silent.
    status = 200;
    posted.clear();
    await runBridge(
      lines: stdinLines(<String>[notification]),
      writeLine: written.add,
      post: (String body) async {
        posted.add(body);
        return HttpPostResult(200, '{"jsonrpc":"2.0","result":{}}');
      },
    );
    expect(posted, hasLength(1));
    expect(written, isEmpty);
  });

  test('non-JSON-RPC HTTP error envelope is wrapped as -32002', () async {
    final request = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 5,
      'method': 'tools/list',
    });
    await runBridge(
      lines: stdinLines(<String>[request]),
      writeLine: written.add,
      post: (String body) async => HttpPostResult(
        401,
        '{"error":{"code":"unauthorized","message":"invalid token"}}',
      ),
    );
    expect(written, hasLength(1));
    final echoed = jsonDecode(written.single) as Map<String, dynamic>;
    expect(echoed['id'], 5);
    expect(echoed['error']['code'], -32002);
    expect(echoed['error']['data']['status'], 401);
  });

  test('server JSON-RPC error envelope on 400 passes through untouched',
      () async {
    final request = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 9,
      'method': 'nope',
    });
    const errorLine =
        '{"jsonrpc":"2.0","id":9,"error":{"code":-32601,"message":"Method not found: nope"}}';
    await runBridge(
      lines: stdinLines(<String>[request]),
      writeLine: written.add,
      post: (String body) async => HttpPostResult(400, errorLine),
    );
    expect(written, <String>[errorLine]);
  });

  test('malformed stdin lines are dropped with a stderr note', () async {
    final valid = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'ping',
    });
    await runBridge(
      lines: stdinLines(<String>['not-json', '  ', valid]),
      writeLine: written.add,
      post: okPoster,
    );
    expect(written, hasLength(1));
    expect(jsonDecode(written.single)['id'], 7);
  });

  test('envError names the missing variable', () {
    expect(envError(<String, String>{}), contains('DAYSPARK_MCP_URL'));
    expect(
      envError(<String, String>{'DAYSPARK_MCP_URL': 'http://x/mcp'}),
      contains('DAYSPARK_MCP_TOKEN'),
    );
    expect(
      envError(<String, String>{
        'DAYSPARK_MCP_URL': 'http://x/mcp',
        'DAYSPARK_MCP_TOKEN': 't',
      }),
      isNull,
    );
    expect(exitConfig, 78);
  });

  test('envError accepts a credentials file path', () {
    final path = writeCredentialsFile(tempDir);
    expect(
      envError(<String, String>{
        'DAYSPARK_MCP_URL': 'http://x/mcp',
        'DAYSPARK_CREDENTIALS_PATH': path,
      }),
      isNull,
    );
    expect(
      envError(<String, String>{
        'DAYSPARK_MCP_URL': 'http://x/mcp',
        'DAYSPARK_HOME': tempDir.path,
      }),
      isNull,
    );
    expect(
      envError(<String, String>{
        'DAYSPARK_MCP_URL': 'http://x/mcp',
        'HOME': tempDir.path,
      }),
      contains('DAYSPARK_MCP_TOKEN'),
    );
  });

  test('credentialsFilePath precedence', () {
    expect(
      credentialsFilePath(<String, String>{
        'DAYSPARK_CREDENTIALS_PATH': 'D:/explicit.json',
        'DAYSPARK_HOME': 'D:/home',
        'HOME': 'D:/user',
        'USERPROFILE': 'D:/profile',
      }),
      'D:/explicit.json',
    );
    expect(
      credentialsFilePath(<String, String>{
        'DAYSPARK_HOME': 'D:/home',
        'HOME': 'D:/user',
        'USERPROFILE': 'D:/profile',
      }),
      'D:/home/credentials.json',
    );
    expect(
      credentialsFilePath(<String, String>{
        'HOME': 'D:/user',
        'USERPROFILE': 'D:/profile',
      }),
      'D:/user/.dayspark/credentials.json',
    );
    expect(
      credentialsFilePath(<String, String>{'USERPROFILE': 'D:/profile'}),
      'D:/profile/.dayspark/credentials.json',
    );
    expect(credentialsFilePath(<String, String>{}), isNull);
  });

  group('RefreshingPoster', () {
    const rpcOk = '{"jsonrpc":"2.0","id":7,"result":{"ok":true}}';

    test('401 refreshes once, retries with rotated token and persists tokens',
        () async {
      final credentialsPath = writeCredentialsFile(tempDir);
      final seenTokens = <String>[];
      var refreshCalls = 0;
      Uri? refreshUri;
      Map<String, dynamic>? refreshBody;
      final poster = RefreshingPoster(
        endpoint: Uri.parse('http://localhost:8787/mcp'),
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        credentialsPath: credentialsPath,
        postWithToken: (String token, String body) async {
          seenTokens.add(token);
          if (token == 'access-1') {
            return const HttpPostResult(401, '{"error":{"code":"unauthorized"}}');
          }
          return const HttpPostResult(200, rpcOk);
        },
        postRefresh: (Uri uri, String body) async {
          refreshCalls++;
          refreshUri = uri;
          refreshBody = jsonDecode(body) as Map<String, dynamic>;
          return HttpPostResult(
            200,
            jsonEncode(<String, Object?>{
              'accessToken': 'access-2',
              'refreshToken': 'refresh-2',
              'tokenType': 'Bearer',
              'expiresIn': 900,
            }),
          );
        },
      );
      final request = jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 7,
        'method': 'initialize',
      });
      await runBridge(
        lines: stdinLines(<String>[request]),
        writeLine: written.add,
        post: poster.post,
      );

      expect(refreshCalls, 1);
      expect(refreshUri.toString(), 'http://localhost:8787/auth/refresh');
      expect(refreshBody, <String, Object?>{'refreshToken': 'refresh-1'});
      expect(seenTokens, <String>['access-1', 'access-2']);
      expect(written, <String>[rpcOk]);

      final saved = jsonDecode(
        File(credentialsPath).readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(saved['accessToken'], 'access-2');
      expect(saved['refreshToken'], 'refresh-2');
      expect(saved['server'], 'http://localhost:8787');
      expect(saved['userId'], 'user-1');
      // Atomic replace via temp file: no leftovers next to the credentials.
      expect(
        tempDir.listSync().map((e) => e.uri.pathSegments.last),
        <String>['credentials.json'],
      );
    });

    test('notification frames also refresh and retry', () async {
      final credentialsPath = writeCredentialsFile(tempDir);
      final seenTokens = <String>[];
      var refreshCalls = 0;
      final poster = RefreshingPoster(
        endpoint: Uri.parse('http://localhost:8787/mcp'),
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        credentialsPath: credentialsPath,
        postWithToken: (String token, String body) async {
          seenTokens.add(token);
          if (token == 'access-1') {
            return const HttpPostResult(401, '{"error":{"code":"unauthorized"}}');
          }
          return const HttpPostResult(202, '');
        },
        postRefresh: (Uri uri, String body) async {
          refreshCalls++;
          return HttpPostResult(
            200,
            jsonEncode(<String, Object?>{
              'accessToken': 'access-2',
              'refreshToken': 'refresh-2',
            }),
          );
        },
      );
      final notification = jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      await runBridge(
        lines: stdinLines(<String>[notification]),
        writeLine: written.add,
        post: poster.post,
      );

      expect(refreshCalls, 1);
      expect(seenTokens, <String>['access-1', 'access-2']);
      expect(written, isEmpty);
    });

    test('failed refresh reports session expired and does not retry', () async {
      final credentialsPath = writeCredentialsFile(tempDir);
      final seenTokens = <String>[];
      var refreshCalls = 0;
      final poster = RefreshingPoster(
        endpoint: Uri.parse('http://localhost:8787/mcp'),
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        credentialsPath: credentialsPath,
        postWithToken: (String token, String body) async {
          seenTokens.add(token);
          return const HttpPostResult(401, '{"error":{"code":"unauthorized"}}');
        },
        postRefresh: (Uri uri, String body) async {
          refreshCalls++;
          return const HttpPostResult(
            401,
            '{"error":{"code":"unauthorized","message":"invalid refresh token"}}',
          );
        },
      );
      final request = jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'tools/list',
      });
      await runBridge(
        lines: stdinLines(<String>[request]),
        writeLine: written.add,
        post: poster.post,
      );

      expect(refreshCalls, 1);
      expect(seenTokens, <String>['access-1']);
      expect(written, hasLength(1));
      final echoed = jsonDecode(written.single) as Map<String, dynamic>;
      expect(echoed['id'], 5);
      expect(echoed['error']['code'], -32002);
      expect(
        echoed['error']['message'],
        'session expired — run dayspark login',
      );
      final saved = jsonDecode(
        File(credentialsPath).readAsStringSync(),
      ) as Map<String, dynamic>;
      expect(saved['accessToken'], 'access-1');
      expect(saved['refreshToken'], 'refresh-1');
    });

    test('concurrent 401s share a single refresh (single-flight)', () async {
      final credentialsPath = writeCredentialsFile(tempDir);
      final seenTokens = <String>[];
      var refreshCalls = 0;
      final poster = RefreshingPoster(
        endpoint: Uri.parse('http://localhost:8787/mcp'),
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
        credentialsPath: credentialsPath,
        postWithToken: (String token, String body) async {
          seenTokens.add(token);
          if (token == 'access-1') {
            return const HttpPostResult(401, '{"error":{"code":"unauthorized"}}');
          }
          return const HttpPostResult(200, rpcOk);
        },
        postRefresh: (Uri uri, String body) async {
          refreshCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return HttpPostResult(
            200,
            jsonEncode(<String, Object?>{
              'accessToken': 'access-2',
              'refreshToken': 'refresh-2',
            }),
          );
        },
      );
      final results = await Future.wait(<Future<HttpPostResult>>[
        poster.post('{"jsonrpc":"2.0","id":1,"method":"ping"}'),
        poster.post('{"jsonrpc":"2.0","id":2,"method":"ping"}'),
      ]);

      expect(refreshCalls, 1);
      expect(results.every((r) => r.statusCode == 200 && r.body == rpcOk), true);
      expect(seenTokens.where((t) => t == 'access-2'), hasLength(2));
    });

    test('static token mode without refresh token returns 401 unchanged',
        () async {
      final poster = RefreshingPoster(
        endpoint: Uri.parse('http://localhost:8787/mcp'),
        accessToken: 'static-token',
        postWithToken: (String token, String body) async {
          expect(token, 'static-token');
          return const HttpPostResult(401, '{"error":{"code":"unauthorized"}}');
        },
        postRefresh: (Uri uri, String body) async =>
            throw StateError('refresh must not be called'),
      );
      final result = await poster.post('{"jsonrpc":"2.0","id":1,"method":"ping"}');
      expect(result.statusCode, 401);
    });
  });

  test('bin exits 78 when DAYSPARK_MCP_URL is missing', () async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      <String>['run', 'bin/mcp_stdio_wrapper.dart'],
      environment: <String, String>{
        'DAYSPARK_MCP_URL': '',
        'DAYSPARK_MCP_LOCAL': '0',
        'DAYSPARK_LOCAL_MCP_DISCOVERY':
            '${tempDir.path}${Platform.pathSeparator}missing_local_mcp.json',
      },
    );
    expect(result.exitCode, 78, reason: result.stderr.toString());
    expect(result.stderr.toString(), contains('DAYSPARK_MCP_URL'));
  });

  group('local discovery mode', () {
    test('envError accepts explicit local mode and existing discovery file', () {
      expect(
        envError(<String, String>{'DAYSPARK_MCP_LOCAL': '1'}),
        isNull,
      );
      final discoveryPath = '${tempDir.path}${Platform.pathSeparator}local_mcp.json';
      File(discoveryPath).writeAsStringSync(jsonEncode(<String, Object?>{
        'url': 'http://127.0.0.1:5555/mcp',
        'token': 'local-token',
      }));
      expect(
        envError(<String, String>{
          'DAYSPARK_LOCAL_MCP_DISCOVERY': discoveryPath,
        }),
        isNull,
      );
      expect(envError(<String, String>{}), contains('DAYSPARK_MCP_URL'));
    });

    test('localDiscoveryFilePath precedence', () {
      expect(
        localDiscoveryFilePath(<String, String>{
          'DAYSPARK_LOCAL_MCP_DISCOVERY': 'D:/explicit.json',
          'DAYSPARK_HOME': 'D:/home',
          'HOME': 'D:/user',
          'USERPROFILE': 'D:/profile',
        }),
        'D:/explicit.json',
      );
      expect(
        localDiscoveryFilePath(<String, String>{
          'DAYSPARK_HOME': 'D:/home',
          'HOME': 'D:/user',
        }),
        'D:/home/local_mcp.json',
      );
      expect(
        localDiscoveryFilePath(<String, String>{'HOME': 'D:/user'}),
        'D:/user/.dayspark/local_mcp.json',
      );
      expect(
        localDiscoveryFilePath(<String, String>{'USERPROFILE': 'D:/profile'}),
        'D:/profile/.dayspark/local_mcp.json',
      );
      expect(localDiscoveryFilePath(<String, String>{}), isNull);
    });

    test('posts to the loopback url with the discovery token', () async {
      final seen = <String>[];
      final poster = LocalDiscoveryPoster(
        discoveryPath: 'D:/fake/local_mcp.json',
        readFile: (String path) async => jsonEncode(<String, Object?>{
          'url': 'http://127.0.0.1:5555/mcp',
          'token': 'tok-1',
        }),
        postWithToken: (Uri url, String token, String body) async {
          seen.add('$url|$token|$body');
          return const HttpPostResult(200, '{"jsonrpc":"2.0","id":1,"result":{}}');
        },
      );
      final result = await poster.post('{"jsonrpc":"2.0","id":1,"method":"ping"}');
      expect(result.statusCode, 200);
      expect(seen.single, contains('http://127.0.0.1:5555/mcp|tok-1|'));
    });

    test('re-reads discovery and retries when the app restarted with a new token',
        () async {
      var reads = 0;
      final tokens = <String>[];
      final poster = LocalDiscoveryPoster(
        discoveryPath: 'D:/fake/local_mcp.json',
        readFile: (String path) async {
          reads++;
          return jsonEncode(<String, Object?>{
            'url': reads == 1
                ? 'http://127.0.0.1:5555/mcp'
                : 'http://127.0.0.1:6666/mcp',
            'token': reads == 1 ? 'old-token' : 'new-token',
          });
        },
        postWithToken: (Uri url, String token, String body) async {
          tokens.add('$url|$token');
          if (token == 'old-token') {
            return const HttpPostResult(401, '{"error":"unauthorized"}');
          }
          return const HttpPostResult(200, '{"jsonrpc":"2.0","id":1,"result":{}}');
        },
      );
      final result = await poster.post('{}');
      expect(result.statusCode, 200);
      expect(reads, 2);
      expect(tokens, <String>[
        'http://127.0.0.1:5555/mcp|old-token',
        'http://127.0.0.1:6666/mcp|new-token',
      ]);
    });

    test('missing discovery file surfaces a clear app-not-running error',
        () async {
      final poster = LocalDiscoveryPoster(
        discoveryPath: 'D:/fake/missing.json',
        startupWait: Duration.zero,
        readFile: (String path) async =>
            throw const FileSystemException('not found'),
        postWithToken: (Uri url, String token, String body) async =>
            const HttpPostResult(200, '{}'),
      );
      await expectLater(
        poster.post('{}'),
        throwsA(
          predicate(
            (Object error) =>
                '$error'.contains('DaySpark desktop app is not running'),
          ),
        ),
      );
    });
  });

  group('resolveSpaceSlug', () {
    test('uses the enclosing git root from a nested working directory', () {
      final temp = Directory.systemTemp.createTempSync('dayspark_space_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final repo = Directory('${temp.path}/Dayspark Demo')..createSync();
      Directory('${repo.path}/.git').createSync();
      final nested = Directory('${repo.path}/packages/app')
        ..createSync(recursive: true);

      expect(
        resolveSpaceSlug(env: const {}, cwd: nested.path),
        'dayspark-demo',
      );
    });

    test('falls back to the nearest project manifest when there is no git',
        () {
      final temp = Directory.systemTemp.createTempSync('dayspark_space_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final app = Directory('${temp.path}/Notes App')..createSync();
      File('${app.path}/package.json').writeAsStringSync('{}');
      final nested = Directory('${app.path}/src')..createSync();

      expect(resolveSpaceSlug(env: const {}, cwd: nested.path), 'notes-app');
    });

    test('marker file overrides git root and env overrides marker', () {
      final temp = Directory.systemTemp.createTempSync('dayspark_space_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final repo = Directory('${temp.path}/Repo')..createSync();
      Directory('${repo.path}/.git').createSync();
      File('${repo.path}/.dayspark-space').writeAsStringSync('Acme Space\n');
      final nested = Directory('${repo.path}/src')..createSync();

      expect(
        resolveSpaceSlug(env: const {}, cwd: nested.path),
        'acme-space',
      );
      expect(
        resolveSpaceSlug(
          env: const {'DAYSPARK_SPACE': 'Env Target'},
          cwd: nested.path,
        ),
        'env-target',
      );
      expect(
        resolveSpaceSlug(
          env: const {'DAYSPARK_PROJECT': 'Legacy Env'},
          cwd: nested.path,
        ),
        'legacy-env',
      );
    });

    test('plain directory falls back to personal, never its folder name', () {
      final temp = Directory.systemTemp.createTempSync('dayspark_space_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final standalone = Directory('${temp.path}/Scratch Pad')
        ..createSync();
      expect(
        resolveSpaceSlug(env: const {}, cwd: standalone.path),
        'personal',
      );
      expect(
        resolveSpaceSlug(
          env: const {'DAYSPARK_SPACE': '///'},
          cwd: standalone.path,
        ),
        'personal',
      );
    });
  });
}
