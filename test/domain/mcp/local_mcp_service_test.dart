import 'dart:convert';
import 'dart:io';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/mcp/local_mcp_service.dart';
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
}
