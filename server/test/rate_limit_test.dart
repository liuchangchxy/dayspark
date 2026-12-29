import 'dart:convert';
import 'dart:io';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

class _FakeConnectionInfo implements HttpConnectionInfo {
  _FakeConnectionInfo(String address)
    : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get localPort => 8787;

  @override
  int get remotePort => 12345;
}

Uri _uri(String path) => Uri.parse('http://localhost$path');

Future<Response> _postJson(
  Handler handler,
  String path,
  Map<String, Object?> body, {
  Map<String, String>? headers,
  String? peerIp,
}) async {
  return await handler(
    Request(
      'POST',
      _uri(path),
      headers: {'content-type': 'application/json', ...?headers},
      body: jsonEncode(body),
      context: peerIp == null
          ? null
          : {'shelf.io.connection_info': _FakeConnectionInfo(peerIp)},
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
    Request req({String? peerIp, String? xff}) => Request(
      'POST',
      _uri('/auth/login'),
      headers: xff == null ? null : {'x-forwarded-for': xff},
      context: peerIp == null
          ? null
          : {'shelf.io.connection_info': _FakeConnectionInfo(peerIp)},
    );

    test('ignores X-Forwarded-For by default and without connection info', () {
      expect(clientIp(req(xff: '203.0.113.10')), 'unknown');
      expect(clientIp(req()), 'unknown');
      expect(
        clientIp(req(peerIp: '198.51.100.7', xff: '203.0.113.10')),
        '198.51.100.7',
      );
    });

    test('ignores X-Forwarded-For when direct peer is not a trusted proxy', () {
      final trusted = [TrustedProxy.parse('10.0.0.0/8')];
      expect(
        clientIp(
          req(peerIp: '198.51.100.7', xff: '203.0.113.10'),
          trustedProxies: trusted,
        ),
        '198.51.100.7',
      );
    });

    test('parses X-Forwarded-For right-to-left only from trusted proxies', () {
      final trusted = [
        TrustedProxy.parse('127.0.0.1'),
        TrustedProxy.parse('10.0.0.0/8'),
        TrustedProxy.parse('::1'),
        TrustedProxy.parse('::ffff:192.0.2.0/120'),
      ];

      // Single-layer proxy overwrite.
      expect(
        clientIp(
          req(peerIp: '127.0.0.1', xff: '203.0.113.10'),
          trustedProxies: trusted,
        ),
        '203.0.113.10',
      );

      // IPv4-mapped IPv6 peer matches IPv4 trusted proxy and CIDR.
      expect(
        clientIp(
          req(peerIp: '::ffff:127.0.0.1', xff: '203.0.113.11'),
          trustedProxies: trusted,
        ),
        '203.0.113.11',
      );
      expect(
        clientIp(
          req(peerIp: '192.0.2.42', xff: '203.0.113.12'),
          trustedProxies: trusted,
        ),
        '203.0.113.12',
      );

      // Multi-hop: skips trusted hops and ignores spoofed leftmost entry.
      expect(
        clientIp(
          req(
            peerIp: '10.0.0.5',
            xff: '198.51.100.99, 203.0.113.20, 10.0.0.2',
          ),
          trustedProxies: trusted,
        ),
        '203.0.113.20',
      );

      // IPv6 trusted proxy.
      expect(
        clientIp(
          req(peerIp: '::1', xff: '2001:db8::5'),
          trustedProxies: trusted,
        ),
        '2001:db8::5',
      );

      // Empty or malformed header fails closed to the direct peer IP.
      expect(
        clientIp(req(peerIp: '10.0.0.5', xff: '  ,  '), trustedProxies: trusted),
        '10.0.0.5',
      );
      expect(
        clientIp(
          req(peerIp: '10.0.0.5', xff: '203.0.113.10, not-an-ip'),
          trustedProxies: trusted,
        ),
        '10.0.0.5',
      );
    });

    test('all-trusted chain returns leftmost valid trusted hop', () {
      final trusted = [TrustedProxy.parse('10.0.0.0/8')];
      expect(
        clientIp(
          req(peerIp: '10.0.0.5', xff: '10.0.0.1, 10.0.0.2'),
          trustedProxies: trusted,
        ),
        '10.0.0.1',
      );
    });
  });

  group('AppServer rate limit middleware', () {
    test('spoofed X-Forwarded-For cannot bypass limits without TRUSTED_PROXIES',
        () async {
      final app = AppServer(
        const Config(
          dbPath: ':memory:',
          port: 0,
          jwtSecret: 'test-secret',
          allowOpenRegister: true,
          rateLimitLogin: RateLimitRule(limit: 1, window: Duration(minutes: 1)),
        ),
      );
      addTearDown(app.close);

      final first = await _postJson(
        app.handler,
        '/auth/login',
        {'email': 'ghost@example.com', 'password': 'wrong'},
        peerIp: '203.0.113.50',
        headers: {'x-forwarded-for': '198.51.100.1'},
      );
      expect(first.statusCode, 401);

      final spoofed = await _postJson(
        app.handler,
        '/auth/login',
        {'email': 'ghost@example.com', 'password': 'wrong'},
        peerIp: '203.0.113.50',
        headers: {'x-forwarded-for': '198.51.100.2'},
      );
      expect(spoofed.statusCode, 429);
      expect(((await _json(spoofed))['error'] as Map)['code'], errRateLimited);
    });

    test('rate-limits auth/register, auth/login, auth/refresh, and oauth/register independently',
        () async {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final app = AppServer(
        const Config(
          dbPath: ':memory:',
          port: 0,
          jwtSecret: 'test-secret',
          allowOpenRegister: true,
          trustedProxies: ['10.0.0.0/8'],
          rateLimitRegister: RateLimitRule(limit: 1, window: Duration(hours: 1)),
          rateLimitLogin: RateLimitRule(limit: 2, window: Duration(minutes: 1)),
          rateLimitRefresh: RateLimitRule(limit: 2, window: Duration(minutes: 1)),
          rateLimitOauthRegister: RateLimitRule(limit: 1, window: Duration(minutes: 1)),
        ),
        clock: () => now,
      );
      addTearDown(app.close);

      const proxyPeer = '10.0.0.5';
      const ipA = {'x-forwarded-for': '198.51.100.1'};
      const ipASpoofed = {'x-forwarded-for': '203.0.113.99, 198.51.100.1'};
      const ipB = {'x-forwarded-for': '198.51.100.2'};

      // 1) /auth/register: 1/hour/IP
      final reg1 = await _postJson(app.handler, '/auth/register', {
        'email': 'rl1@example.com',
        'password': 'password123',
      }, peerIp: proxyPeer, headers: ipA);
      expect(reg1.statusCode, 201);
      final reg2 = await _postJson(app.handler, '/auth/register', {
        'email': 'rl2@example.com',
        'password': 'password123',
      }, peerIp: proxyPeer, headers: ipASpoofed);
      expect(reg2.statusCode, 429);
      expect(reg2.headers['retry-after'], '3600');
      expect(((await _json(reg2))['error'] as Map)['code'], errRateLimited);

      // Trailing slash does not bypass the bucket.
      final regSlash = await _postJson(app.handler, '/auth/register/', {
        'email': 'rl3@example.com',
        'password': 'password123',
      }, peerIp: proxyPeer, headers: ipA);
      expect(regSlash.statusCode, 429);

      // Different IP is unaffected.
      final regOtherIp = await _postJson(app.handler, '/auth/register', {
        'email': 'rl-other@example.com',
        'password': 'password123',
      }, peerIp: proxyPeer, headers: ipB);
      expect(regOtherIp.statusCode, 201);

      // 2) /auth/login: 2/min/IP
      for (var i = 0; i < 2; i++) {
        final login = await _postJson(app.handler, '/auth/login', {
          'email': 'rl1@example.com',
          'password': 'wrong',
        }, peerIp: proxyPeer, headers: ipA);
        expect(login.statusCode, 401);
      }
      final loginBlocked = await _postJson(app.handler, '/auth/login', {
        'email': 'rl1@example.com',
        'password': 'wrong',
      }, peerIp: proxyPeer, headers: ipASpoofed);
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
        }, peerIp: proxyPeer, headers: ipA);
        expect(refresh.statusCode, 401);
      }
      final refreshBlocked = await _postJson(app.handler, '/auth/refresh', {
        'refreshToken': 'invalid',
      }, peerIp: proxyPeer, headers: ipA);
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
      }, peerIp: proxyPeer, headers: ipA);
      expect(dcr1.statusCode, 201);
      final dcr2 = await _postJson(app.handler, '/oauth/register', {
        'client_name': 'Connector 2',
        'redirect_uris': ['https://example.com/cb'],
      }, peerIp: proxyPeer, headers: ipA);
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
      }, peerIp: proxyPeer, headers: ipA);
      expect(loginOk.statusCode, 200);
      final dcrOk = await _postJson(app.handler, '/oauth/register', {
        'client_name': 'Connector 3',
        'redirect_uris': ['https://example.com/cb'],
      }, peerIp: proxyPeer, headers: ipA);
      expect(dcrOk.statusCode, 201);
      final regStillBlocked = await _postJson(app.handler, '/auth/register', {
        'email': 'rl4@example.com',
        'password': 'password123',
      }, peerIp: proxyPeer, headers: ipA);
      expect(regStillBlocked.statusCode, 429);
    });

    test('rate-limits POST /oauth/authorize and POST /oauth/token independently',
        () async {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final app = AppServer(
        const Config(
          dbPath: ':memory:',
          port: 0,
          jwtSecret: 'test-secret',
        ),
        clock: () => now,
      );
      addTearDown(app.close);

      Future<Response> postForm(String path, String peerIp) async =>
          app.handler(
        Request(
          'POST',
          _uri(path),
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: 'csrf=invalid',
          context: {'shelf.io.connection_info': _FakeConnectionInfo(peerIp)},
        ),
      );

      // POST /oauth/authorize: default 10/min/IP. The first 10 pass the
      // middleware and hit the handler (400 bad CSRF), the 11th is 429.
      for (var i = 0; i < defaultOauthAuthorizeRateLimit.limit; i++) {
        final response = await postForm('/oauth/authorize', '203.0.113.70');
        expect(response.statusCode, 400);
      }
      final authorizeBlocked = await postForm(
        '/oauth/authorize',
        '203.0.113.70',
      );
      expect(authorizeBlocked.statusCode, 429);
      expect(authorizeBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(authorizeBlocked))['error'] as Map)['code'],
        errRateLimited,
      );
      // Trailing slash shares the bucket.
      final authorizeSlash = await postForm(
        '/oauth/authorize/',
        '203.0.113.70',
      );
      expect(authorizeSlash.statusCode, 429);

      // Different IP is unaffected.
      final authorizeOtherIp = await postForm(
        '/oauth/authorize',
        '203.0.113.71',
      );
      expect(authorizeOtherIp.statusCode, 400);

      // POST /oauth/token: default 30/min/IP, independent bucket.
      for (var i = 0; i < defaultOauthTokenRateLimit.limit; i++) {
        final response = await postForm('/oauth/token', '203.0.113.70');
        expect(response.statusCode, 400);
      }
      final tokenBlocked = await postForm('/oauth/token', '203.0.113.70');
      expect(tokenBlocked.statusCode, 429);
      expect(tokenBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(tokenBlocked))['error'] as Map)['code'],
        errRateLimited,
      );

      // Advancing one minute unblocks both buckets.
      now = now.add(const Duration(seconds: 60));
      expect(
        (await postForm('/oauth/authorize', '203.0.113.70')).statusCode,
        400,
      );
      expect((await postForm('/oauth/token', '203.0.113.70')).statusCode, 400);
    });

    test('rate-limits GET /oauth/authorize and POST /oauth/revoke independently',
        () async {
      var now = DateTime.utc(2026, 12, 28, 12, 0, 0);
      final app = AppServer(
        const Config(
          dbPath: ':memory:',
          port: 0,
          jwtSecret: 'test-secret',
        ),
        clock: () => now,
      );
      addTearDown(app.close);

      Future<Response> getAuthorize(String path, String peerIp) async =>
          app.handler(
        Request(
          'GET',
          _uri(path),
          context: {'shelf.io.connection_info': _FakeConnectionInfo(peerIp)},
        ),
      );
      Future<Response> postRevoke(String path, String peerIp) async =>
          app.handler(
        Request(
          'POST',
          _uri(path),
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: 'client_id=unknown&token=invalid',
          context: {'shelf.io.connection_info': _FakeConnectionInfo(peerIp)},
        ),
      );

      // GET /oauth/authorize: default 30/min/IP.
      for (var i = 0; i < defaultOauthAuthorizeGetRateLimit.limit; i++) {
        final response = await getAuthorize('/oauth/authorize', '203.0.113.80');
        expect(response.statusCode, 400);
      }
      final getBlocked = await getAuthorize('/oauth/authorize', '203.0.113.80');
      expect(getBlocked.statusCode, 429);
      expect(getBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(getBlocked))['error'] as Map)['code'],
        errRateLimited,
      );
      // Trailing slash shares the bucket.
      expect(
        (await getAuthorize('/oauth/authorize/', '203.0.113.80')).statusCode,
        429,
      );
      // Different IP is unaffected.
      expect(
        (await getAuthorize('/oauth/authorize', '203.0.113.81')).statusCode,
        400,
      );

      // POST /oauth/revoke: default 30/min/IP, independent bucket.
      for (var i = 0; i < defaultOauthRevokeRateLimit.limit; i++) {
        final response = await postRevoke('/oauth/revoke', '203.0.113.80');
        expect(response.statusCode, 401);
      }
      final revokeBlocked = await postRevoke('/oauth/revoke', '203.0.113.80');
      expect(revokeBlocked.statusCode, 429);
      expect(revokeBlocked.headers['retry-after'], '60');
      expect(
        ((await _json(revokeBlocked))['error'] as Map)['code'],
        errRateLimited,
      );
      expect(
        (await postRevoke('/oauth/revoke/', '203.0.113.80')).statusCode,
        429,
      );
      expect(
        (await postRevoke('/oauth/revoke', '203.0.113.81')).statusCode,
        401,
      );

      // POST /oauth/authorize bucket is independent from GET /oauth/authorize.
      final postAuth = await app.handler(
        Request(
          'POST',
          _uri('/oauth/authorize'),
          headers: {'content-type': 'application/x-www-form-urlencoded'},
          body: 'csrf=invalid',
          context: {
            'shelf.io.connection_info': _FakeConnectionInfo('203.0.113.80'),
          },
        ),
      );
      expect(postAuth.statusCode, 400);

      // Advancing one minute unblocks both buckets.
      now = now.add(const Duration(seconds: 60));
      expect(
        (await getAuthorize('/oauth/authorize', '203.0.113.80')).statusCode,
        400,
      );
      expect(
        (await postRevoke('/oauth/revoke', '203.0.113.80')).statusCode,
        401,
      );
    });
  });
}
