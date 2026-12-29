import 'dart:convert';
import 'dart:io';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/mcp/local_mcp_service.dart';
import 'package:dayspark/domain/mcp/local_mcp_service_io.dart'
    show maxLocalMcpRequestBodyBytes;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late AppDatabase db;
  late LocalMcpHandle handle;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('dayspark_local_mcp_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    handle = await startLocalMcpServer(
      db,
      discoveryPath: '${tempDir.path}/local_mcp.json',
    );
  });

  tearDown(() async {
    await handle.stop();
    await db.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<Map<String, dynamic>> post(
    String endpoint,
    String? token,
    Map<String, Object?> payload,
  ) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(endpoint));
      request.headers.contentType = ContentType.json;
      if (token != null) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $token',
        );
      }
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return <String, Object?>{
        'status': response.statusCode,
        'body': jsonDecode(text),
      };
    } finally {
      client.close(force: true);
    }
  }

  test('loopback server writes discovery file, enforces token, serves MCP',
      () async {
    final discoveryFile = File('${tempDir.path}/local_mcp.json');
    expect(discoveryFile.existsSync(), isTrue);
    final discovery =
        jsonDecode(discoveryFile.readAsStringSync()) as Map<String, dynamic>;
    final url = discovery['url'] as String;
    final token = discovery['token'] as String;
    expect(url, startsWith('http://127.0.0.1:'));
    expect(token, isNotEmpty);

    final unauthorized = await post(url, null, <String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'ping',
    });
    expect(unauthorized['status'], 401);

    final created = await post(url, token, <String, Object?>{
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/call',
      'params': <String, Object?>{
        'name': 'create_task',
        'arguments': <String, Object?>{'title': 'From loopback test'},
      },
    });
    expect(created['status'], 200);
    final createdBody = created['body'] as Map<String, dynamic>;
    expect(createdBody['error'], isNull);
    final content =
        (createdBody['result']['content'] as List).first as Map<String, dynamic>;
    expect(content['text'], contains('From loopback test'));

    final todos = await db.select(db.todos).get();
    expect(todos.single.summary, 'From loopback test');

    await handle.stop();
    expect(discoveryFile.existsSync(), isFalse);
  });

  test('rejects oversized request bodies with 413 and stays healthy', () async {
    final discoveryFile = File('${tempDir.path}/local_mcp.json');
    final discovery =
        jsonDecode(discoveryFile.readAsStringSync()) as Map<String, dynamic>;
    final url = discovery['url'] as String;
    final token = discovery['token'] as String;

    // 1. Oversized request with explicit Content-Length fast path.
    final oversizedPayload = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 10,
      'method': 'ping',
      'params': <String, Object?>{
        'pad': 'a' * (maxLocalMcpRequestBodyBytes + 1024),
      },
    });
    final oversizedBytes = utf8.encode(oversizedPayload);
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.contentLength = oversizedBytes.length;
      req.add(oversizedBytes);
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      expect(resp.statusCode, 413);
      final body = jsonDecode(text) as Map<String, dynamic>;
      expect(body['error'], isA<Map<String, dynamic>>());
      expect(
        (body['error'] as Map<String, dynamic>)['message'],
        contains('limit'),
      );
    } finally {
      client.close(force: true);
    }

    // 2. Oversized chunked request (no Content-Length) hits streaming cap.
    final chunkedClient = HttpClient();
    try {
      final req = await chunkedClient.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.chunkedTransferEncoding = true;
      final chunk = List<int>.filled(64 * 1024, 0x61); // 64 KiB of 'a'
      final fullChunks = maxLocalMcpRequestBodyBytes ~/ chunk.length;
      for (var i = 0; i < fullChunks; i++) {
        req.add(chunk);
      }
      // Push just past the limit so the streaming loop aborts immediately.
      req.add(List<int>.filled(1024, 0x61));
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      expect(resp.statusCode, 413);
      final body = jsonDecode(text) as Map<String, dynamic>;
      expect(body['error'], isA<Map<String, dynamic>>());
    } finally {
      chunkedClient.close(force: true);
    }

    // 3. Normal-sized request still succeeds after 413 rejections.
    final ok = await post(url, token, <String, Object?>{
      'jsonrpc': '2.0',
      'id': 11,
      'method': 'ping',
    });
    expect(ok['status'], 200);
    final okBody = ok['body'] as Map<String, dynamic>;
    expect(okBody['error'], isNull);
  });

  test('returns HTTP 400 with generic JSON error on invalid UTF-8 body',
      () async {
    final discoveryFile = File('${tempDir.path}/local_mcp.json');
    final discovery =
        jsonDecode(discoveryFile.readAsStringSync()) as Map<String, dynamic>;
    final url = discovery['url'] as String;
    final token = discovery['token'] as String;

    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(url));
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      // Invalid UTF-8 byte sequence (lone continuation + truncated lead bytes).
      req.add(const <int>[0x80, 0xff, 0xc3, 0x28]);
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      expect(resp.statusCode, 400);
      final body = jsonDecode(text) as Map<String, dynamic>;
      expect(body['jsonrpc'], '2.0');
      expect(body['id'], isNull);
      final error = body['error'] as Map<String, dynamic>;
      expect(error['code'], -32700);
      expect(error['message'], 'Parse error');
      expect(text, isNot(contains('FormatException')));
      expect(text, isNot(contains('Extension byte')));
    } finally {
      client.close(force: true);
    }

    // Server remains healthy after bad UTF-8 input.
    final ok = await post(url, token, <String, Object?>{
      'jsonrpc': '2.0',
      'id': 12,
      'method': 'ping',
    });
    expect(ok['status'], 200);
    expect((ok['body'] as Map<String, dynamic>)['error'], isNull);
  });
}
