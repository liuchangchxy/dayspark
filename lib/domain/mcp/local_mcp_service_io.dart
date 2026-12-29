import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dayspark/core/utils/platform_target.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:flutter/foundation.dart';

import 'local_mcp_service_stub.dart';
import 'local_mcp_shuttle.dart';

/// Maximum allowed request body size for the local loopback MCP server (1 MiB).
const int maxLocalMcpRequestBodyBytes = 1024 * 1024;

class _RequestBodyRead {
  const _RequestBodyRead({this.body, this.exceededSubscription});

  final String? body;
  final StreamSubscription<List<int>>? exceededSubscription;

  bool get tooLarge => exceededSubscription != null || body == null;
}

/// Reads an HTTP request body as UTF-8 while enforcing [maxBytes] on the wire.
///
/// Rejects oversized `Content-Length` values immediately and pauses streaming
/// as soon as the accumulated byte count exceeds [maxBytes], returning the
/// paused subscription so the caller can cancel it only after sending HTTP 413.
Future<_RequestBodyRead> _readRequestBody(
  HttpRequest request,
  int maxBytes,
) async {
  if (request.contentLength > maxBytes) {
    return const _RequestBodyRead();
  }
  final builder = BytesBuilder(copy: false);
  var totalBytes = 0;
  final completer = Completer<_RequestBodyRead>();
  late final StreamSubscription<List<int>> subscription;
  subscription = request.listen(
    (List<int> chunk) {
      if (completer.isCompleted) return;
      totalBytes += chunk.length;
      if (totalBytes > maxBytes) {
        subscription.pause();
        completer.complete(
          _RequestBodyRead(exceededSubscription: subscription),
        );
        return;
      }
      builder.add(chunk);
    },
    onError: (Object error, StackTrace stackTrace) {
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    },
    onDone: () {
      if (!completer.isCompleted) {
        try {
          completer.complete(
            _RequestBodyRead(body: utf8.decode(builder.takeBytes())),
          );
        } on Object catch (error, stackTrace) {
          completer.completeError(error, stackTrace);
        }
      }
    },
    cancelOnError: true,
  );
  return completer.future;
}

/// Resolves where the desktop app publishes its loopback MCP connection.
///
/// Mirrors the stdio wrapper's credential path precedence so every agent
/// client configured with the same home directory finds the same file.
String? localMcpDiscoveryPath(Map<String, String> env) {
  final explicit = env['DAYSPARK_LOCAL_MCP_DISCOVERY'];
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final home = env['DAYSPARK_HOME'];
  if (home != null && home.isNotEmpty) return '$home/local_mcp.json';
  final userHome = env['HOME'];
  if (userHome != null && userHome.isNotEmpty) {
    return '$userHome/.dayspark/local_mcp.json';
  }
  final profile = env['USERPROFILE'];
  if (profile != null && profile.isNotEmpty) {
    return '$profile/.dayspark/local_mcp.json';
  }
  return null;
}

Future<LocalMcpHandle> startLocalMcpServer(
  AppDatabase db, {
  String? discoveryPath,
}) async {
  if (!isDesktop) {
    return const NoopLocalMcpHandle();
  }
  final resolvedDiscoveryPath =
      discoveryPath ?? localMcpDiscoveryPath(Platform.environment);
  if (resolvedDiscoveryPath == null) {
    debugPrint('local mcp: no home directory to publish discovery file');
    return const NoopLocalMcpHandle();
  }

  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  } on Object catch (error) {
    debugPrint('local mcp: failed to bind loopback: $error');
    return const NoopLocalMcpHandle();
  }

  final token = base64Url
      .encode(List<int>.generate(32, (_) => Random.secure().nextInt(256)))
      .replaceAll('=', '');
  final url = 'http://127.0.0.1:${server.port}/mcp';
  final service = _LocalMcpServer(
    db,
    token,
    server,
    discoveryPath: resolvedDiscoveryPath,
  );
  try {
    await _writeDiscoveryFile(resolvedDiscoveryPath, url, server.port, token);
  } on Object catch (error) {
    debugPrint('local mcp: failed to write discovery file: $error');
    await server.close(force: true);
    return const NoopLocalMcpHandle();
  }
  debugPrint('local mcp: listening on $url');
  service.start();
  return service;
}

Future<void> _writeDiscoveryFile(
  String path,
  String url,
  int port,
  String token,
) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  final tmp = File('$path.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp');
  await tmp.writeAsString(
    jsonEncode(<String, Object?>{
      'version': 1,
      'url': url,
      'port': port,
      'token': token,
      'pid': pid,
      'startedAt': DateTime.now().toUtc().toIso8601String(),
    }),
    flush: true,
  );
  await tmp.rename(path);
  if (!isWindows) {
    try {
      await Process.run('chmod', <String>['600', path]);
    } on Object {
      // Best effort; the file is only reachable from the user's home.
    }
  }
}

class _LocalMcpServer implements LocalMcpHandle {
  _LocalMcpServer(
    this.db,
    this.token,
    this.server, {
    required String? discoveryPath,
  }) : _discoveryPath = discoveryPath;

  final AppDatabase db;
  final String token;
  final HttpServer server;
  final String? _discoveryPath;

  Future<void> _tail = Future<void>.value();
  bool _stopped = false;

  void start() {
    server.listen(
      _handle,
      onError: (Object error) => debugPrint('local mcp: server error: $error'),
    );
  }

  Future<T> _serialize<T>(Future<T> Function() action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    await previous;
    try {
      return await action();
    } finally {
      done.complete();
    }
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (request.method == 'GET' && request.uri.path == '/health') {
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(<String, Object?>{'ok': true, 'app': 'dayspark'}));
        await request.response.close();
        return;
      }
      if (request.method != 'POST' || request.uri.path != '/mcp') {
        request.response
          ..statusCode = 404
          ..write('not found');
        await request.response.close();
        return;
      }
      final authorization = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      if (authorization != 'Bearer $token') {
        request.response
          ..statusCode = 401
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(<String, Object?>{
              'error': 'unauthorized: use the token from local_mcp.json',
            }),
          );
        await request.response.close();
        return;
      }
      final _RequestBodyRead read;
      try {
        read = await _readRequestBody(request, maxLocalMcpRequestBodyBytes);
      } on FormatException {
        try {
          request.response
            ..statusCode = HttpStatus.badRequest
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, Object?>{
                'jsonrpc': '2.0',
                'id': null,
                'error': <String, Object?>{
                  'code': -32700,
                  'message': 'Parse error',
                },
              }),
            );
          await request.response.close();
        } on Object {
          // Response may already be closed.
        }
        return;
      }
      if (read.tooLarge) {
        try {
          request.response
            ..statusCode = HttpStatus.requestEntityTooLarge
            ..persistentConnection = false
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode(<String, Object?>{
                'jsonrpc': '2.0',
                'id': null,
                'error': <String, Object?>{
                  'code': -32600,
                  'message':
                      'request body exceeds the ${maxLocalMcpRequestBodyBytes ~/ 1024}KB limit',
                },
              }),
            );
          await request.response.close();
        } on Object {
          // Response may already be closed.
        } finally {
          final subscription = read.exceededSubscription;
          if (subscription != null) {
            unawaited(subscription.cancel());
          }
        }
        return;
      }
      final space =
          request.headers.value('x-dayspark-space') ??
          request.headers.value('x-dayspark-project');
      final result = await _serialize(
        () => LocalMcpShuttle(db).handleJsonRpc(read.body!, space: space),
      );
      request.response
        ..statusCode = result.statusCode
        ..headers.contentType = ContentType.json
        ..write(result.body);
      await request.response.close();
    } on Object catch (error) {
      debugPrint('local mcp: request failed: $error');
      try {
        request.response
          ..statusCode = 500
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(<String, Object?>{
              'jsonrpc': '2.0',
              'id': null,
              'error': <String, Object?>{
                'code': -32603,
                'message': 'internal server error',
              },
            }),
          );
        await request.response.close();
      } on Object {
        // Response may already be closed.
      }
    }
  }

  @override
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    await server.close(force: true);
    final path = _discoveryPath;
    if (path == null) return;
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map && decoded['token'] == token) {
        await file.delete();
      }
    } on Object {
      // Best effort cleanup; a stale file is rejected by the wrapper's retry.
    }
  }
}
