import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

Uri _uri(String path) => Uri.parse('http://localhost$path');

void main() {
  late AppServer app;

  setUp(() {
    app = AppServer(
      const Config(dbPath: ':memory:', port: 0, jwtSecret: 'test-secret'),
    );
  });

  tearDown(() async {
    await app.close();
  });

  test('GET /health returns ok, version and closed registration by default',
      () async {
    final response = await app.handler(Request('GET', _uri('/health')));

    expect(response.statusCode, 200);
    final body =
        jsonDecode(await response.readAsString()) as Map<String, dynamic>;
    expect(body['ok'], true);
    expect(body['version'], serverVersion);
    expect(body['openRegister'], false);
  });

  test('POST /health returns ok, version and openRegister', () async {
    final response = await app.handler(Request('POST', _uri('/health')));

    expect(response.statusCode, 200);
    final body =
        jsonDecode(await response.readAsString()) as Map<String, dynamic>;
    expect(body['ok'], true);
    expect(body['version'], serverVersion);
    expect(body['openRegister'], false);
  });

  group('openRegister reflects ALLOW_OPEN_REGISTER', () {
    for (final entry in const [
      ('0', false),
      ('1', true),
    ]) {
      test('ALLOW_OPEN_REGISTER=${entry.$1} -> ${entry.$2}', () async {
        final configured = AppServer(
          Config.fromEnv({
            'JWT_SECRET': 'test-secret',
            'DB_PATH': ':memory:',
            'PORT': '0',
            'ALLOW_OPEN_REGISTER': entry.$1,
          }),
        );
        addTearDown(configured.close);
        final response =
            await configured.handler(Request('GET', _uri('/health')));

        expect(response.statusCode, 200);
        final body =
            jsonDecode(await response.readAsString()) as Map<String, dynamic>;
        expect(body['ok'], true);
        expect(body['version'], serverVersion);
        expect(body['openRegister'], entry.$2);
      });
    }
  });

  test('unknown route returns 404 error envelope', () async {
    final response = await app.handler(Request('GET', _uri('/nope')));

    expect(response.statusCode, 404);
    final body =
        jsonDecode(await response.readAsString()) as Map<String, dynamic>;
    final error = body['error'] as Map<String, dynamic>;
    expect(error['code'], errValidation);
    expect(error['message'], 'not found');
  });
}
