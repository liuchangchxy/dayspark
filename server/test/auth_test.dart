import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

Uri _uri(String path) => Uri.parse('http://localhost$path');

Future<Response> _postJson(
  Handler handler,
  String path,
  Map<String, Object?> body,
) async {
  return await handler(
    Request(
      'POST',
      _uri(path),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body),
    ),
  );
}

String _errorCode(String body) {
  final decoded = jsonDecode(body) as Map<String, dynamic>;
  final error = decoded['error'] as Map<String, dynamic>;
  return error['code'] as String;
}

void main() {
  late AppServer app;

  setUp(() {
    app = AppServer(
      const Config(
        dbPath: ':memory:',
        port: 0,
        jwtSecret: 'test-secret',
        allowOpenRegister: true,
      ),
    );
  });

  tearDown(() async {
    await app.close();
  });

  test('register is disabled (403 envelope) by default', () async {
    final closedApp = AppServer(
      const Config(dbPath: ':memory:', port: 0, jwtSecret: 'test-secret'),
    );
    addTearDown(closedApp.close);

    expect(closedApp.config.allowOpenRegister, isFalse);
    final res = await _postJson(closedApp.handler, '/auth/register', {
      'email': 'blocked@example.com',
      'password': 'password123',
    });
    expect(res.statusCode, 403);
    final body = jsonDecode(await res.readAsString()) as Map<String, dynamic>;
    final error = body['error'] as Map<String, dynamic>;
    expect(error['code'], errRegistrationDisabled);
    expect(error['message'], contains('disabled'));

    final users = await closedApp.db.select(closedApp.db.users).get();
    expect(users, isEmpty);
  });

  test('register -> login -> refresh rotates, old refresh rejected', () async {
    final register = await _postJson(app.handler, '/auth/register', {
      'email': 'alice@example.com',
      'password': 'password123',
    });
    expect(register.statusCode, 201);
    final registered =
        jsonDecode(await register.readAsString()) as Map<String, dynamic>;
    expect(registered['userId'], isNotEmpty);
    expect(registered['accessToken'], isNotEmpty);
    expect(registered['refreshToken'], isNotEmpty);

    final login = await _postJson(app.handler, '/auth/login', {
      'email': 'alice@example.com',
      'password': 'password123',
    });
    expect(login.statusCode, 200);
    final loggedIn =
        jsonDecode(await login.readAsString()) as Map<String, dynamic>;
    final firstRefresh = loggedIn['refreshToken'] as String;
    expect(firstRefresh, isNotEmpty);

    final refresh = await _postJson(app.handler, '/auth/refresh', {
      'refreshToken': firstRefresh,
    });
    expect(refresh.statusCode, 200);
    final rotated =
        jsonDecode(await refresh.readAsString()) as Map<String, dynamic>;
    final secondRefresh = rotated['refreshToken'] as String;
    expect(secondRefresh, isNotEmpty);
    expect(secondRefresh, isNot(firstRefresh));
    expect(rotated['accessToken'], isNotEmpty);

    final reuse = await _postJson(app.handler, '/auth/refresh', {
      'refreshToken': firstRefresh,
    });
    expect(reuse.statusCode, 401);
    expect(_errorCode(await reuse.readAsString()), errUnauthorized);

    // Reuse detection revokes the whole family: the successor from the
    // rotation above must die together with the replayed token.
    final familyRevoked = await _postJson(app.handler, '/auth/refresh', {
      'refreshToken': secondRefresh,
    });
    expect(familyRevoked.statusCode, 401);
    expect(_errorCode(await familyRevoked.readAsString()), errUnauthorized);
  });

  test(
    'concurrent refresh with same token: one 200, one 401, single successor',
    () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'email': 'race@example.com',
        'password': 'password123',
      });
      expect(register.statusCode, 201);
      final registered =
          jsonDecode(await register.readAsString()) as Map<String, dynamic>;
      final firstRefresh = registered['refreshToken'] as String;

      final responses = await Future.wait([
        _postJson(app.handler, '/auth/refresh', {'refreshToken': firstRefresh}),
        _postJson(app.handler, '/auth/refresh', {'refreshToken': firstRefresh}),
      ]);
      final statuses = responses.map((r) => r.statusCode).toList()..sort();
      expect(statuses, [200, 401]);

      final tokenHash = app.auth.hashRefreshToken(firstRefresh);
      final original = await (app.db.select(
        app.db.refreshTokens,
      )..where((t) => t.tokenHash.equals(tokenHash))).getSingle();
      final familyRows = await (app.db.select(
        app.db.refreshTokens,
      )..where((t) => t.familyId.equals(original.familyId))).get();
      // The loser of the rotation race must not commit a second successor.
      final successors = familyRows.where((r) => r.id != original.id).toList();
      expect(successors, hasLength(1));
      // Its fall-through executed the family-revoke replay path, so no token
      // in the chain stays live (theft defense holds even under the race).
      expect(familyRows.where((r) => r.revokedAt == null), isEmpty);
    },
  );

  test('login with wrong password returns 401 unauthorized', () async {
    final register = await _postJson(app.handler, '/auth/register', {
      'email': 'bob@example.com',
      'password': 'password123',
    });
    expect(register.statusCode, 201);

    final login = await _postJson(app.handler, '/auth/login', {
      'email': 'bob@example.com',
      'password': 'wrong-password',
    });
    expect(login.statusCode, 401);
    expect(_errorCode(await login.readAsString()), errUnauthorized);
  });

  test('login with unknown email returns 401 unauthorized', () async {
    final login = await _postJson(app.handler, '/auth/login', {
      'email': 'ghost@example.com',
      'password': 'password123',
    });
    expect(login.statusCode, 401);
    expect(_errorCode(await login.readAsString()), errUnauthorized);
  });

  group('plain username (stored in users.email)', () {
    test('register and login with username, and 409 on duplicate', () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'username': 'chang',
        'password': 'password123',
      });
      expect(register.statusCode, 201);
      final registered =
          jsonDecode(await register.readAsString()) as Map<String, dynamic>;
      expect(registered['userId'], isNotEmpty);
      final users = await app.db.select(app.db.users).get();
      expect(users.single.email, 'chang');

      final login = await _postJson(app.handler, '/auth/login', {
        'username': 'chang',
        'password': 'password123',
      });
      expect(login.statusCode, 200);
      final loggedIn =
          jsonDecode(await login.readAsString()) as Map<String, dynamic>;
      expect(loggedIn['userId'], registered['userId']);

      final duplicate = await _postJson(app.handler, '/auth/register', {
        'username': 'chang',
        'password': 'password456',
      });
      expect(duplicate.statusCode, 409);
      expect(_errorCode(await duplicate.readAsString()), errConflict);
    });

    test('legacy email field stays supported on both routes', () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'email': '1344967911@qq.com',
        'password': 'password123',
      });
      expect(register.statusCode, 201);
      final login = await _postJson(app.handler, '/auth/login', {
        'email': '1344967911@qq.com',
        'password': 'password123',
      });
      expect(login.statusCode, 200);
      final loginByUsername = await _postJson(app.handler, '/auth/login', {
        'username': '1344967911@qq.com',
        'password': 'password123',
      });
      expect(loginByUsername.statusCode, 200);
    });

    test('invalid usernames are rejected with 400', () async {
      // Keep under the 5/h/IP register and 10/m/IP login anonymous limits.
      final bad = ['a', 'a b', 'a' * 65, '-abc'];
      for (final value in bad) {
        final register = await _postJson(app.handler, '/auth/register', {
          'username': value,
          'password': 'password123',
        });
        expect(register.statusCode, 400, reason: 'register rejected $value');
        expect(_errorCode(await register.readAsString()), errValidation);

        final login = await _postJson(app.handler, '/auth/login', {
          'username': value,
          'password': 'password123',
        });
        expect(login.statusCode, 400, reason: 'login rejected $value');
        expect(_errorCode(await login.readAsString()), errValidation);
      }
    });

    test('username is trimmed and lowercased before storage', () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'username': '  Dev_01  ',
        'password': 'password123',
      });
      expect(register.statusCode, 201);
      final users = await app.db.select(app.db.users).get();
      expect(users.single.email, 'dev_01');

      final login = await _postJson(app.handler, '/auth/login', {
        'username': 'DEV_01',
        'password': 'password123',
      });
      expect(login.statusCode, 200);
    });

    test('username takes precedence when both username and email are present', () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'username': 'alice-mac',
        'email': 'alice@example.com',
        'password': 'password123',
      });
      expect(register.statusCode, 201);
      final users = await app.db.select(app.db.users).get();
      expect(users.single.email, 'alice-mac');
    });
  });

  test('duplicate register returns 409 conflict', () async {
    final first = await _postJson(app.handler, '/auth/register', {
      'email': 'carol@example.com',
      'password': 'password123',
    });
    expect(first.statusCode, 201);

    final second = await _postJson(app.handler, '/auth/register', {
      'email': 'carol@example.com',
      'password': 'password456',
    });
    expect(second.statusCode, 409);
    expect(_errorCode(await second.readAsString()), errConflict);
  });

  test('register with short password returns 400 validation', () async {
    final register = await _postJson(app.handler, '/auth/register', {
      'email': 'dave@example.com',
      'password': 'short',
    });
    expect(register.statusCode, 400);
    expect(_errorCode(await register.readAsString()), errValidation);
  });

  test('protected route requires valid bearer token', () async {
    final register = await _postJson(app.handler, '/auth/register', {
      'email': 'erin@example.com',
      'password': 'password123',
    });
    final registered =
        jsonDecode(await register.readAsString()) as Map<String, dynamic>;
    final accessToken = registered['accessToken'] as String;
    final userId = registered['userId'] as String;

    final anonymous = await app.handler(Request('GET', _uri('/auth/me')));
    expect(anonymous.statusCode, 401);
    expect(_errorCode(await anonymous.readAsString()), errUnauthorized);

    final garbage = await app.handler(
      Request(
        'GET',
        _uri('/auth/me'),
        headers: {'authorization': 'Bearer not-a-token'},
      ),
    );
    expect(garbage.statusCode, 401);

    final wrongScheme = await app.handler(
      Request(
        'GET',
        _uri('/auth/me'),
        headers: {'authorization': 'Basic dXNlcjpwYXNz'},
      ),
    );
    expect(wrongScheme.statusCode, 401);

    final authorized = await app.handler(
      Request(
        'GET',
        _uri('/auth/me'),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
    );
    expect(authorized.statusCode, 200);
    final me =
        jsonDecode(await authorized.readAsString()) as Map<String, dynamic>;
    expect(me['userId'], userId);
  });

  group('requireAuth middleware', () {
    late Auth auth;

    setUp(() {
      auth = app.auth;
    });

    test('missing header yields 401 envelope', () async {
      final handler = auth.requireAuth(
        (request, context) async => Response(200, body: context.userId),
      );
      final response = await handler(Request('GET', _uri('/protected')));
      expect(response.statusCode, 401);
      expect(_errorCode(await response.readAsString()), errUnauthorized);
    });

    test('valid token passes AuthContext through', () async {
      final handler = auth.requireAuth(
        (request, context) async => Response(200, body: context.userId),
      );
      final token = auth.issueAccessToken('user-123');
      final response = await handler(
        Request(
          'GET',
          _uri('/protected'),
          headers: {'authorization': 'Bearer $token'},
        ),
      );
      expect(response.statusCode, 200);
      expect(await response.readAsString(), 'user-123');
    });

    test('expired token is rejected', () async {
      final handler = auth.requireAuth(
        (request, context) async => Response(200, body: context.userId),
      );
      final now = DateTime.now().toUtc();
      final jwt = JWT({
        'sub': 'user-123',
        'iat':
            now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch ~/
            1000,
        'exp':
            now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch ~/
            1000,
      });
      final expired = jwt.sign(SecretKey('test-secret'));
      final response = await handler(
        Request(
          'GET',
          _uri('/protected'),
          headers: {'authorization': 'Bearer $expired'},
        ),
      );
      expect(response.statusCode, 401);
      expect(_errorCode(await response.readAsString()), errUnauthorized);
    });
  });

  group('legacy POST body cap (readJsonObject)', () {
    Future<Response> postRaw(String path, String rawBody) async =>
        await app.handler(
          Request(
            'POST',
            _uri(path),
            headers: {'content-type': 'application/json'},
            body: rawBody,
          ),
        );

    test('login over the 256KB cap returns the 413 envelope', () async {
      final oversized = List.filled(256 * 1024 + 1, 'x').join();
      final response = await postRaw('/auth/login', oversized);
      expect(response.statusCode, 413);
      final decoded =
          jsonDecode(await response.readAsString()) as Map<String, dynamic>;
      final error = decoded['error'] as Map<String, dynamic>;
      expect(error['code'], errValidation);
      expect(error['message'], contains('256KB'));
    });

    test('login exactly at the 256KB cap parses through', () async {
      final register = await _postJson(app.handler, '/auth/register', {
        'email': 'cap@example.com',
        'password': 'password123',
      });
      expect(register.statusCode, 201);

      const placeholder = 'PAD';
      const base = '{"email":"cap@example.com","password":"password123",'
          '"pad":"$placeholder"}';
      final padLength = 256 * 1024 - base.length + placeholder.length;
      expect(padLength, greaterThan(0));
      final body = base.replaceFirst(
        placeholder,
        List.filled(padLength, 'a').join(),
      );
      expect(utf8.encode(body).length, 256 * 1024);

      final response = await postRaw('/auth/login', body);
      final text = await response.readAsString();
      expect(response.statusCode, 200, reason: text);
      final decoded = jsonDecode(text) as Map<String, dynamic>;
      expect(decoded['accessToken'], isNotEmpty);
    });
  });
}
