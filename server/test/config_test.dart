import 'dart:io';

import 'package:dayspark_server/server.dart';
import 'package:test/test.dart';

void main() {
  group('Config.fromEnv', () {
    test('fails fast by default when JWT_SECRET is missing, empty, or default', () {
      expect(() => Config.fromEnv(const {}), throwsStateError);
      expect(() => Config.fromEnv(const {'JWT_SECRET': ''}), throwsStateError);
      expect(
        () => Config.fromEnv(const {'JWT_SECRET': '   '}),
        throwsStateError,
      );
      expect(
        () => Config.fromEnv(const {'JWT_SECRET': insecureDevJwtSecret}),
        throwsStateError,
      );
    });

    test('ALLOW_INSECURE_DEV_SECRET=1 opts into dev default outside REQUIRE_JWT_SECRET', () {
      final config = Config.fromEnv(const {
        'ALLOW_INSECURE_DEV_SECRET': '1',
      });
      expect(config.jwtSecret, insecureDevJwtSecret);
      expect(config.dbPath, './data/dayspark.db');
      expect(config.port, 8787);
      expect(config.allowOpenRegister, isFalse);
      expect(config.maxUserAttachmentBytes, defaultMaxUserAttachmentBytes);
      expect(defaultMaxUserAttachmentBytes, 1024 * 1024 * 1024);
      expect(
        config.attachmentOrphanGracePeriod,
        defaultAttachmentOrphanGracePeriod,
      );
      expect(
        config.attachmentOrphanSweepInterval,
        defaultAttachmentOrphanSweepInterval,
      );
      expect(config.trustedProxies, isEmpty);
      expect(config.sseMaxConnections, defaultSseMaxConnections);
      expect(config.sseMaxConnectionsPerUser, defaultSseMaxConnectionsPerUser);
      expect(config.rateLimitRegister.limit, defaultRegisterRateLimit.limit);
      expect(config.rateLimitLogin.limit, defaultLoginRateLimit.limit);
      expect(config.rateLimitRefresh.limit, defaultRefreshRateLimit.limit);
      expect(
        config.rateLimitOauthRegister.limit,
        defaultOauthRegisterRateLimit.limit,
      );
    });

    test('explicit JWT_SECRET is used verbatim', () {
      final config = Config.fromEnv(const {
        'JWT_SECRET': 'real-secret',
        'PORT': '9000',
        'DB_PATH': '/data/x.db',
      });
      expect(config.jwtSecret, 'real-secret');
      expect(config.port, 9000);
      expect(config.dbPath, '/data/x.db');
      expect(config.allowOpenRegister, isFalse);
    });

    test('Docker mode (REQUIRE_JWT_SECRET=1) fails fast on empty or default secret even with dev flag',
        () {
      expect(
        () => Config.fromEnv(const {'REQUIRE_JWT_SECRET': '1'}),
        throwsStateError,
      );
      expect(
        () => Config.fromEnv(const {
          'REQUIRE_JWT_SECRET': '1',
          'JWT_SECRET': '',
        }),
        throwsStateError,
      );
      expect(
        () => Config.fromEnv(const {
          'REQUIRE_JWT_SECRET': '1',
          'JWT_SECRET': insecureDevJwtSecret,
        }),
        throwsStateError,
      );
      expect(
        () => Config.fromEnv(const {
          'REQUIRE_JWT_SECRET': '1',
          'ALLOW_INSECURE_DEV_SECRET': '1',
        }),
        throwsStateError,
      );
    });

    test('Docker mode boots when a secret is provided', () {
      final config = Config.fromEnv(const {
        'REQUIRE_JWT_SECRET': '1',
        'JWT_SECRET': 'compose-secret',
      });
      expect(config.jwtSecret, 'compose-secret');
    });

    test('ALLOW_OPEN_REGISTER enables open registration only when set to 1', () {
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'ALLOW_OPEN_REGISTER': '0',
        }).allowOpenRegister,
        isFalse,
      );
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'ALLOW_OPEN_REGISTER': 'true',
        }).allowOpenRegister,
        isFalse,
      );
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'ALLOW_OPEN_REGISTER': '1',
        }).allowOpenRegister,
        isTrue,
      );
    });

    test('rate limits and SSE caps parse positive ints and fall back otherwise', () {
      final custom = Config.fromEnv(const {
        'JWT_SECRET': 'real-secret',
        'SSE_MAX_CONNECTIONS': '42',
        'SSE_MAX_CONNECTIONS_PER_USER': '3',
        'RATE_LIMIT_REGISTER_PER_HOUR': '2',
        'RATE_LIMIT_LOGIN_PER_MIN': '7',
        'RATE_LIMIT_REFRESH_PER_MIN': '20',
        'RATE_LIMIT_OAUTH_REGISTER_PER_MIN': '4',
      });
      expect(custom.sseMaxConnections, 42);
      expect(custom.sseMaxConnectionsPerUser, 3);
      expect(custom.rateLimitRegister.limit, 2);
      expect(custom.rateLimitRegister.window, const Duration(hours: 1));
      expect(custom.rateLimitLogin.limit, 7);
      expect(custom.rateLimitRefresh.limit, 20);
      expect(custom.rateLimitOauthRegister.limit, 4);

      final invalid = Config.fromEnv(const {
        'JWT_SECRET': 'real-secret',
        'SSE_MAX_CONNECTIONS': '0',
        'SSE_MAX_CONNECTIONS_PER_USER': '-5',
        'RATE_LIMIT_REGISTER_PER_HOUR': 'abc',
        'RATE_LIMIT_LOGIN_PER_MIN': '0',
        'RATE_LIMIT_REFRESH_PER_MIN': '-1',
        'RATE_LIMIT_OAUTH_REGISTER_PER_MIN': '',
      });
      expect(invalid.sseMaxConnections, defaultSseMaxConnections);
      expect(invalid.sseMaxConnectionsPerUser, defaultSseMaxConnectionsPerUser);
      expect(invalid.rateLimitRegister.limit, defaultRegisterRateLimit.limit);
      expect(invalid.rateLimitLogin.limit, defaultLoginRateLimit.limit);
      expect(invalid.rateLimitRefresh.limit, defaultRefreshRateLimit.limit);
      expect(
        invalid.rateLimitOauthRegister.limit,
        defaultOauthRegisterRateLimit.limit,
      );
    });

    test('MAX_USER_ATTACHMENT_BYTES parses positive ints and falls back otherwise', () {
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'MAX_USER_ATTACHMENT_BYTES': '2048',
        }).maxUserAttachmentBytes,
        2048,
      );
      for (final raw in ['', '0', '-1', 'abc']) {
        expect(
          Config.fromEnv({
            'JWT_SECRET': 'real-secret',
            'MAX_USER_ATTACHMENT_BYTES': raw,
          }).maxUserAttachmentBytes,
          defaultMaxUserAttachmentBytes,
          reason: 'expected default fallback for "$raw"',
        );
      }
    });

    test('ATTACHMENT_ORPHAN_* parse durations and fall back cleanly', () {
      final custom = Config.fromEnv(const {
        'JWT_SECRET': 'real-secret',
        'ATTACHMENT_ORPHAN_GRACE_SECONDS': '120',
        'ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS': '0',
      });
      expect(custom.attachmentOrphanGracePeriod, const Duration(seconds: 120));
      expect(custom.attachmentOrphanSweepInterval, Duration.zero);

      for (final raw in ['', '0', '-1', 'abc']) {
        expect(
          Config.fromEnv({
            'JWT_SECRET': 'real-secret',
            'ATTACHMENT_ORPHAN_GRACE_SECONDS': raw,
          }).attachmentOrphanGracePeriod,
          defaultAttachmentOrphanGracePeriod,
          reason: 'expected default grace period fallback for "$raw"',
        );
      }
      for (final raw in ['', '-1', 'abc']) {
        expect(
          Config.fromEnv({
            'JWT_SECRET': 'real-secret',
            'ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS': raw,
          }).attachmentOrphanSweepInterval,
          defaultAttachmentOrphanSweepInterval,
          reason: 'expected default sweep interval fallback for "$raw"',
        );
      }
    });

    test('TRUSTED_PROXIES parses valid IP/CIDR entries and fails fast on invalid ones', () {
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'TRUSTED_PROXIES': '   ,  ',
        }).trustedProxies,
        isEmpty,
      );
      expect(
        Config.fromEnv(const {
          'JWT_SECRET': 'real-secret',
          'TRUSTED_PROXIES': '127.0.0.1, ::1, 10.0.0.0/8, fc00::/7',
        }).trustedProxies,
        ['127.0.0.1', '::1', '10.0.0.0/8', 'fc00::/7'],
      );
      for (final bad in [
        'not-an-ip',
        '10.0.0.1/33',
        '10.0.0.1/-1',
        '10.0.0.1/abc',
        '::1/129',
        '10.0.0.1/24/8',
      ]) {
        expect(
          () => Config.fromEnv({
            'JWT_SECRET': 'real-secret',
            'TRUSTED_PROXIES': bad,
          }),
          throwsStateError,
          reason: 'expected failure for "$bad"',
        );
      }
    });

    test('docker-compose.yml forwards security and rate-limit env vars', () {
      final compose = File('docker-compose.yml').readAsStringSync();
      for (final key in [
        'JWT_SECRET',
        'REQUIRE_JWT_SECRET',
        'ALLOW_OPEN_REGISTER',
        'TRUSTED_PROXIES',
        'RATE_LIMIT_REGISTER_PER_HOUR',
        'RATE_LIMIT_LOGIN_PER_MIN',
        'RATE_LIMIT_REFRESH_PER_MIN',
        'RATE_LIMIT_OAUTH_REGISTER_PER_MIN',
        'SSE_MAX_CONNECTIONS',
        'SSE_MAX_CONNECTIONS_PER_USER',
        'MAX_USER_ATTACHMENT_BYTES',
        'ATTACHMENT_ORPHAN_GRACE_SECONDS',
        'ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS',
      ]) {
        expect(compose, contains('$key:'), reason: 'missing $key in compose');
      }
    });
  });
}
