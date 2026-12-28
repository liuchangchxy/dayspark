import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

Uri _uri(String path) => Uri.parse('http://localhost$path');

Future<Response> _postJson(
  Handler handler,
  String path,
  Map<String, Object?> body, {
  Map<String, String>? headers,
}) async {
  return await handler(
    Request(
      'POST',
      _uri(path),
      headers: {'content-type': 'application/json', ...?headers},
      body: jsonEncode(body),
    ),
  );
}

Future<Map<String, dynamic>> _json(Response response) async =>
    jsonDecode(await response.readAsString()) as Map<String, dynamic>;

void main() {
  group('SlidingWindowLimiter', () {
    test('enforces limit within window, computes Retry-After, and expires deterministically',
        () {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final limiter = SlidingWindowLimiter(clock: () => now);
      const rule = RateLimitRule(limit: 2, window: Duration(seconds: 60));

      expect(limiter.check('b', '1.2.3.4', rule).allowed, isTrue);

      now = now.add(const Duration(seconds: 20));
      expect(limiter.check('b', '1.2.3.4', rule).allowed, isTrue);

      now = now.add(const Duration(seconds: 5));
      final denied = limiter.check('b', '1.2.3.4', rule);
      expect(denied.allowed, isFalse);
      // Oldest hit was at t=0, expires at t=60; now is t=25 -> 35s left.
      expect(denied.retryAfterSeconds, 35);

      // Bucket isolation: different bucket is allowed.
      expect(limiter.check('other', '1.2.3.4', rule).allowed, isTrue);
      // IP isolation: different IP is allowed.
      expect(limiter.check('b', '5.6.7.8', rule).allowed, isTrue);

      // Advance to exact expiration of the first hit (t=60).
      now = DateTime.utc(2026, 12, 28, 12, 1, 0);
      expect(limiter.check('b', '1.2.3.4', rule).allowed, isTrue);

      // Next request at t=60 is blocked until second hit (t=20 -> t=80).
      final deniedAgain = limiter.check('b', '1.2.3.4', rule);
      expect(deniedAgain.allowed, isFalse);
      expect(deniedAgain.retryAfterSeconds, 20);
    });

    test('rounds sub-second Retry-After up to at least 1 second', () {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final limiter = SlidingWindowLimiter(clock: () => now);
      const rule = RateLimitRule(limit: 1, window: Duration(seconds: 10));

      expect(limiter.check('b', '1.1.1.1', rule).allowed, isTrue);
      now = now.add(const Duration(milliseconds: 9500));
      final denied = limiter.check('b', '1.1.1.1', rule);
      expect(denied.allowed, isFalse);
      expect(denied.retryAfterSeconds, 1);
    });

    test('bounds tracked keys under spoofed IP churn', () {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final limiter = SlidingWindowLimiter(
        clock: () => now,
        maxKeys: 3,
        pruneEvery: 0,
      );
      const rule = RateLimitRule(limit: 1, window: Duration(seconds: 60));

      for (var i = 0; i < 10; i++) {
        limiter.check('b', '10.0.0.$i', rule);
      }
      expect(limiter.trackedKeyCount, lessThanOrEqualTo(3));

      // Expired entries are pruned before active ones when space is needed.
      now = now.add(const Duration(seconds: 61));
      limiter.check('b', '10.0.0.99', rule);
      expect(limiter.trackedKeyCount, 1);
    });
  });

  group('clientIp', () {
    test('prefers first segment of X-Forwarded-For and falls back to unknown', () {
      final forwarded = Request(
        'POST',
        _uri('/auth/login'),
        headers: {'x-forwarded-for': ' 203.0.113.10 , 10.0.0.1 '},
      );
      expect(clientIp(forwarded), '203.0.113.10');

      final emptyHeader = Request(
        'POST',
        _uri('/auth/login'),
        headers: {'x-forwarded-for': '   , 10.0.0.1'},
      );
      expect(clientIp(emptyHeader), 'unknown');

      final bare = Request('POST', _uri('/auth/login'));
      expect(clientIp(bare), 'unknown');
    });
  });

  group('AppServer rate limit middleware', () {
    test('rate-limits auth/register, auth/login, auth/refresh, and oauth/register independently',
        () async {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final app = AppServer(
        const Config(
          dbPath: ':memory:',
          port: 0,
          jwtSecret: 'test-secret',
          allowOpenRegister: true,
          rateLimitRegister: RateLimitRule(limit: 1, window: Duration(hours: 1)),
          rateLimitLogin: RateLimitRule(limit: 2, window: Duration(minutes: 1)),
          rateLimitRefresh: RateLimitRule(limit: 2, window: Duration(minutes: 1)),
          rateLimitOauthRegister: RateLimitRule(limit: 1, window: Duration(minutes: 1)),
        ),
        clock: () => now,
      );
      addTearDown(app.close);

      const ipA = {'x-forwarded-for': '198.51.100.1'};
      const ipB = {'x-forwarded-for': '198.51.100.2'};

      // 1) /auth/register: 1/hour/IP
      final reg1 = await _postJson(app.handler, '/auth/register', {
        'email': 'rl1@example.com',
        'password': 'password123',
      }, headers: ipA);
      expect(reg1.statusCode, 201);
      final reg2 = await _postJson(app.handler, '/auth/register', {
        'email': 'rl2@example.com',
        'password': 'password123',
      }, headers: ipA);
      expect(reg2.statusCode, 429);
      expect(reg2.headers['retry-after'], '3600');
      expect(((await _json(reg2))['error'] as Map)['code'], errRateLimited);

      // Trailing slash does not bypass the bucket.
      final regSlash = await _postJson(app.handler, '/auth/register/', {
        'email': 'rl3@example.com',
        'password': 'password123',
      }, headers: ipA);
      expect(regSlash.statusCode, 429);

      // Different IP is unaffected.
      final regOtherIp = await _postJson(app.handler, '/auth/register', {
        'email': 'rl-other@example.com',
        'password': 'password123',
      }, headers: ipB);
      expect(regOtherIp.statusCode, 201);

      // 2) /auth/login: 2/min/IP
      for (var i = 0; i < 2; i++) {
        final login = await _postJson(app.handler, '/auth/login', {
          'email': 'rl1@example.com',
          'password': 'wrong',
        }, headers: ipA);
        expect(login.statusCode, 401);
      }
      final loginBlocked = await _postJson(app.handler, '/auth/login', {
        'email': 'rl1@example.com',
        'password': 'wrong',
      }, headers: ipA);
      expect(loginBlocked.statusCode, 429);
      expect(loginBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(loginBlocked))['error'] as Map)['code'],
        errRateLimited,
      );

      // 3) /auth/refresh: 2/min/IP (independent bucket)
      for (var i = 0; i < 2; i++) {
        final refresh = await _postJson(app.handler, '/auth/refresh', {
          'refreshToken': 'invalid',
        }, headers: ipA);
        expect(refresh.statusCode, 401);
      }
      final refreshBlocked = await _postJson(app.handler, '/auth/refresh', {
        'refreshToken': 'invalid',
      }, headers: ipA);
      expect(refreshBlocked.statusCode, 429);
      expect(refreshBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(refreshBlocked))['error'] as Map)['code'],
        errRateLimited,
      );

      // 4) /oauth/register: 1/min/IP
      final dcr1 = await _postJson(app.handler, '/oauth/register', {
        'client_name': 'Connector',
        'redirect_uris': ['https://example.com/cb'],
      }, headers: ipA);
      expect(dcr1.statusCode, 201);
      final dcr2 = await _postJson(app.handler, '/oauth/register', {
        'client_name': 'Connector 2',
        'redirect_uris': ['https://example.com/cb'],
      }, headers: ipA);
      expect(dcr2.statusCode, 429);
      expect(dcr2.headers['retry-after'], '60');
      expect(((await _json(dcr2))['error'] as Map)['code'], errRateLimited);

      // Unlisted routes like /health remain unaffected.
      final health = await app.handler(
        Request('GET', _uri('/health'), headers: ipA),
      );
      expect(health.statusCode, 200);

      // Advancing clock past 1 minute unblocks login/refresh/oauth/register,
      // while /auth/register (1 hour) stays blocked.
      now = now.add(const Duration(seconds: 60));
      final loginOk = await _postJson(app.handler, '/auth/login', {
        'email': 'rl1@example.com',
        'password': 'password123',
      }, headers: ipA);
      expect(loginOk.statusCode, 200);
      final dcrOk = await _postJson(app.handler, '/oauth/register', {
        'client_name': 'Connector 3',
        'redirect_uris': ['https://example.com/cb'],
      }, headers: ipA);
      expect(dcrOk.statusCode, 201);
      final regStillBlocked = await _postJson(app.handler, '/auth/register', {
        'email': 'rl4@example.com',
        'password': 'password123',
      }, headers: ipA);
      expect(regStillBlocked.statusCode, 429);
    });
  });
}
