import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _secret = 'sk-mock-secret-never-log-987654321';

class _CapturedRequest {
  final String method;
  final String path;
  final String rawUri;
  final String? authorization;
  final String body;

  const _CapturedRequest({
    required this.method,
    required this.path,
    required this.rawUri,
    required this.authorization,
    required this.body,
  });
}

Future<({HttpServer server, List<_CapturedRequest> requests})>
_startMockServer(
  Future<void> Function(HttpRequest request, String body) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final requests = <_CapturedRequest>[];
  unawaited(() async {
    await for (final request in server) {
      final body = await utf8.decoder.bind(request).join();
      requests.add(
        _CapturedRequest(
          method: request.method,
          path: request.uri.path,
          rawUri: request.uri.toString(),
          authorization: request.headers.value(HttpHeaders.authorizationHeader),
          body: body,
        ),
      );
      await handler(request, body);
      await request.response.close();
    }
  }());
  addTearDown(() => server.close(force: true));
  return (server: server, requests: requests);
}

Future<List<String>> _captureDebugLogs(Future<void> Function() body) async {
  final logs = <String>[];
  final original = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  try {
    await body();
  } finally {
    debugPrint = original;
  }
  return logs;
}

class _LoopbackOnlyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) {
      if (uri.host != '127.0.0.1' && uri.host != 'localhost') {
        throw SocketException(
          'External network disabled in test: ${uri.host}',
        );
      }
      return Socket.startConnect(uri.host, uri.port);
    };
    return client;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HttpOverrides? previousHttpOverrides;
  setUpAll(() {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _LoopbackOnlyHttpOverrides();
  });
  tearDownAll(() {
    HttpOverrides.global = previousHttpOverrides;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({'app_locale': 'en'});
  });

  group('normalizeAiBaseUrl', () {
    test('trims whitespace and trailing slashes while keeping prefixes', () {
      expect(
        normalizeAiBaseUrl('https://api.openai.com/v1'),
        'https://api.openai.com/v1',
      );
      expect(
        normalizeAiBaseUrl('https://api.openai.com/v1/'),
        'https://api.openai.com/v1',
      );
      expect(
        normalizeAiBaseUrl('https://api.openai.com/v1///'),
        'https://api.openai.com/v1',
      );
      expect(
        normalizeAiBaseUrl('  https://proxy.example.com/custom/prefix/v1///  '),
        'https://proxy.example.com/custom/prefix/v1',
      );
      expect(
        normalizeAiBaseUrl('https://generativelanguage.googleapis.com/v1beta/openai/'),
        'https://generativelanguage.googleapis.com/v1beta/openai',
      );
      expect(
        normalizeAiBaseUrl('http://127.0.0.1:8080/'),
        'http://127.0.0.1:8080',
      );
    });
  });

  group('local mock endpoint normalization', () {
    test('fetchModels and callAiApi emit identical normalized paths', () async {
      final mock = await _startMockServer((request, _) async {
        request.response.headers.contentType = ContentType.json;
        if (request.method == 'GET' && request.uri.path.endsWith('/models')) {
          request.response.write(
            jsonEncode({
              'object': 'list',
              'data': [
                {'id': 'mock-model'},
              ],
            }),
          );
          return;
        }
        if (request.method == 'POST' &&
            request.uri.path.endsWith('/chat/completions')) {
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'role': 'assistant', 'content': 'mock-ok'},
                },
              ],
            }),
          );
          return;
        }
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode({'error': 'unexpected path'}));
      });

      final port = mock.server.port;
      final cases = <({String baseUrl, String expectedPrefix})>[
        (
          baseUrl: 'http://127.0.0.1:$port/custom/prefix/v1',
          expectedPrefix: '/custom/prefix/v1',
        ),
        (
          baseUrl: 'http://127.0.0.1:$port/custom/prefix/v1/',
          expectedPrefix: '/custom/prefix/v1',
        ),
        (
          baseUrl: 'http://127.0.0.1:$port/custom/prefix/v1///',
          expectedPrefix: '/custom/prefix/v1',
        ),
        (
          baseUrl: '  http://127.0.0.1:$port/v1/  ',
          expectedPrefix: '/v1',
        ),
        (
          baseUrl: 'http://127.0.0.1:$port/',
          expectedPrefix: '',
        ),
      ];

      for (final c in cases) {
        mock.requests.clear();
        final models = await fetchModels(c.baseUrl, _secret);
        expect(models, ['mock-model'], reason: 'fetchModels ${c.baseUrl}');
        expect(mock.requests, hasLength(1));
        expect(mock.requests.single.method, 'GET');
        expect(
          mock.requests.single.path,
          '${c.expectedPrefix}/models',
          reason: 'fetchModels path for ${c.baseUrl}',
        );
        expect(mock.requests.single.rawUri, isNot(contains('//')));
        expect(mock.requests.single.authorization, 'Bearer $_secret');

        mock.requests.clear();
        final reply = await callAiApi(
          config: AiConfig(
            apiKey: _secret,
            baseUrl: c.baseUrl,
            model: 'mock-model',
          ),
          systemPrompt: 'sys',
          userPrompt: 'hi',
        );
        expect(reply, 'mock-ok', reason: 'callAiApi ${c.baseUrl}');
        expect(mock.requests, hasLength(1));
        expect(mock.requests.single.method, 'POST');
        expect(
          mock.requests.single.path,
          '${c.expectedPrefix}/chat/completions',
          reason: 'callAiApi path for ${c.baseUrl}',
        );
        expect(mock.requests.single.rawUri, isNot(contains('//')));
        expect(mock.requests.single.authorization, 'Bearer $_secret');
        final decodedBody =
            jsonDecode(mock.requests.single.body) as Map<String, dynamic>;
        expect(decodedBody['model'], 'mock-model');
      }
    });
  });

  group('AiChatNotifier error log redaction', () {
    test('HTTP 401 echoing secret never logs key, header, body, or URL', () async {
      final mock = await _startMockServer((request, _) async {
        request.response.statusCode = HttpStatus.unauthorized;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'error': {
              'message': 'Incorrect API key provided: $_secret',
            },
          }),
        );
      });

      final secretBaseUrl =
          'http://127.0.0.1:${mock.server.port}/proxy/$_secret/v1/';
      final container = ProviderContainer(
        overrides: [
          aiConfigProvider.overrideWith(
            (ref) async => AiConfig(
              apiKey: _secret,
              baseUrl: secretBaseUrl,
              model: 'mock-model',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(aiConfigProvider.future);

      final logs = await _captureDebugLogs(() async {
        await container.read(aiChatProvider.notifier).sendMessage('hello');
      });

      expect(mock.requests, hasLength(1));
      expect(
        mock.requests.single.path,
        '/proxy/$_secret/v1/chat/completions',
      );
      expect(mock.requests.single.rawUri, isNot(contains('//')));

      final messages = container.read(aiChatProvider);
      expect(messages.last.isError, isTrue);
      expect(messages.last.content, isEmpty);

      expect(
        logs,
        contains('ai: chat failed: DioExceptionType.badResponse status=401'),
      );
      for (final line in logs) {
        expect(line, isNot(contains(_secret)));
        expect(line, isNot(contains('Bearer')));
        expect(line, isNot(contains('Authorization')));
        expect(line, isNot(contains('Incorrect API key')));
        expect(line, isNot(contains('/proxy/')));
      }
    });

    test('malformed 200 payload containing secret logs only error type', () async {
      final mock = await _startMockServer((request, _) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'echo': _secret}));
      });

      final container = ProviderContainer(
        overrides: [
          aiConfigProvider.overrideWith(
            (ref) async => AiConfig(
              apiKey: _secret,
              baseUrl: 'http://127.0.0.1:${mock.server.port}/v1/',
              model: 'mock-model',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(aiConfigProvider.future);

      final logs = await _captureDebugLogs(() async {
        await container.read(aiChatProvider.notifier).sendMessage('hello');
      });

      expect(mock.requests.single.path, '/v1/chat/completions');
      final messages = container.read(aiChatProvider);
      expect(messages.last.isError, isTrue);
      expect(messages.last.content, isEmpty);

      expect(logs, hasLength(1));
      expect(logs.single, startsWith('ai: chat failed: '));
      expect(logs.single, isNot(contains(_secret)));
    });

    test('connection failure on secret-bearing URL logs only DioExceptionType', () async {
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = probe.port;
      await probe.close();

      final container = ProviderContainer(
        overrides: [
          aiConfigProvider.overrideWith(
            (ref) async => AiConfig(
              apiKey: _secret,
              baseUrl: 'http://127.0.0.1:$closedPort/proxy/$_secret/v1/',
              model: 'mock-model',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container.read(aiConfigProvider.future);

      final logs = await _captureDebugLogs(() async {
        await container.read(aiChatProvider.notifier).sendMessage('hello');
      });

      final messages = container.read(aiChatProvider);
      expect(messages.last.isError, isTrue);
      expect(messages.last.content, isEmpty);

      expect(logs, hasLength(1));
      expect(logs.single, startsWith('ai: chat failed: DioExceptionType.'));
      expect(logs.single, isNot(contains(_secret)));
      expect(logs.single, isNot(contains('/proxy/')));
    });
  });
}
