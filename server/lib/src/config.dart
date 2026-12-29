import 'dart:io';

import 'attachments/attachment_store.dart';
import 'http.dart';
import 'rate_limit.dart';

const String serverVersion = '0.1.0';
const String insecureDevJwtSecret = 'dayspark-dev-insecure-secret';

class Config {
  const Config({
    required this.dbPath,
    required this.port,
    required this.jwtSecret,
    this.accessTtl = const Duration(minutes: 15),
    this.refreshTtl = const Duration(days: 30),
    this.sseHeartbeat = const Duration(seconds: 25),
    this.attachmentDir = './data/attachments',
    this.maxUserAttachmentBytes = defaultMaxUserAttachmentBytes,
    this.attachmentOrphanGracePeriod = defaultAttachmentOrphanGracePeriod,
    this.attachmentOrphanSweepInterval = defaultAttachmentOrphanSweepInterval,
    this.allowOpenRegister = false,
    this.trustedProxies = const [],
    this.sseMaxConnections = defaultSseMaxConnections,
    this.sseMaxConnectionsPerUser = defaultSseMaxConnectionsPerUser,
    this.rateLimitRegister = defaultRegisterRateLimit,
    this.rateLimitLogin = defaultLoginRateLimit,
    this.rateLimitRefresh = defaultRefreshRateLimit,
    this.rateLimitOauthRegister = defaultOauthRegisterRateLimit,
  });

  factory Config.fromEnv([Map<String, String>? environ]) {
    final env = environ ?? Platform.environment;
    final rawSecret = env['JWT_SECRET'] ?? '';
    final trimmedSecret = rawSecret.trim();
    final isMissingOrDefault =
        trimmedSecret.isEmpty || trimmedSecret == insecureDevJwtSecret;
    final requireSecret = env['REQUIRE_JWT_SECRET'] == '1';
    final allowInsecureDev = env['ALLOW_INSECURE_DEV_SECRET'] == '1';

    // Explicit REQUIRE_JWT_SECRET=1 (set by Docker) always wins, even if
    // ALLOW_INSECURE_DEV_SECRET=1 is accidentally present. Outside Docker,
    // empty/default secrets are still refused unless the explicit local-dev
    // escape hatch is enabled.
    if (requireSecret && isMissingOrDefault) {
      throw StateError(
        'JWT_SECRET must be set to a non-default value when '
        'REQUIRE_JWT_SECRET=1 — generate one with `openssl rand -hex 32`',
      );
    }
    if (isMissingOrDefault && !allowInsecureDev) {
      throw StateError(
        'JWT_SECRET must be set to a non-default value — '
        'generate one with `openssl rand -hex 32`, or set '
        'ALLOW_INSECURE_DEV_SECRET=1 for local development only',
      );
    }
    final List<String> trustedProxies;
    try {
      trustedProxies = parseTrustedProxies(env['TRUSTED_PROXIES']);
    } on FormatException catch (e) {
      throw StateError('Invalid TRUSTED_PROXIES: ${e.message}');
    }
    return Config(
      dbPath: env['DB_PATH'] ?? './data/dayspark.db',
      port: int.tryParse(env['PORT'] ?? '') ?? 8787,
      jwtSecret: isMissingOrDefault ? insecureDevJwtSecret : rawSecret,
      attachmentDir: env['ATTACHMENT_DIR'] ?? './data/attachments',
      maxUserAttachmentBytes: _positiveInt(
        env,
        'MAX_USER_ATTACHMENT_BYTES',
        defaultMaxUserAttachmentBytes,
      ),
      attachmentOrphanGracePeriod: Duration(
        seconds: _positiveInt(
          env,
          'ATTACHMENT_ORPHAN_GRACE_SECONDS',
          defaultAttachmentOrphanGracePeriod.inSeconds,
        ),
      ),
      attachmentOrphanSweepInterval: Duration(
        seconds: _nonNegativeInt(
          env,
          'ATTACHMENT_ORPHAN_SWEEP_INTERVAL_SECONDS',
          defaultAttachmentOrphanSweepInterval.inSeconds,
        ),
      ),
      allowOpenRegister: env['ALLOW_OPEN_REGISTER'] == '1',
      trustedProxies: trustedProxies,
      sseMaxConnections: _positiveInt(
        env,
        'SSE_MAX_CONNECTIONS',
        defaultSseMaxConnections,
      ),
      sseMaxConnectionsPerUser: _positiveInt(
        env,
        'SSE_MAX_CONNECTIONS_PER_USER',
        defaultSseMaxConnectionsPerUser,
      ),
      rateLimitRegister: RateLimitRule(
        limit: _positiveInt(
          env,
          'RATE_LIMIT_REGISTER_PER_HOUR',
          defaultRegisterRateLimit.limit,
        ),
        window: defaultRegisterRateLimit.window,
      ),
      rateLimitLogin: RateLimitRule(
        limit: _positiveInt(
          env,
          'RATE_LIMIT_LOGIN_PER_MIN',
          defaultLoginRateLimit.limit,
        ),
        window: defaultLoginRateLimit.window,
      ),
      rateLimitRefresh: RateLimitRule(
        limit: _positiveInt(
          env,
          'RATE_LIMIT_REFRESH_PER_MIN',
          defaultRefreshRateLimit.limit,
        ),
        window: defaultRefreshRateLimit.window,
      ),
      rateLimitOauthRegister: RateLimitRule(
        limit: _positiveInt(
          env,
          'RATE_LIMIT_OAUTH_REGISTER_PER_MIN',
          defaultOauthRegisterRateLimit.limit,
        ),
        window: defaultOauthRegisterRateLimit.window,
      ),
    );
  }

  final String dbPath;
  final int port;
  final String jwtSecret;
  final Duration accessTtl;
  final Duration refreshTtl;
  final Duration sseHeartbeat;

  /// Attachment blobs are files, not rows: they need their own mount (a
  /// volume in Docker) so a container rebuild does not take user files with
  /// it while the SQLite db survives.
  final String attachmentDir;

  /// Per-account total attachment storage quota in bytes (default 1 GiB).
  /// Enforced atomically on `POST /attachments/upload` and released by
  /// `DELETE /attachments/<ref>`, applied `attachment` deletes/overwrites in
  /// `POST /sync/push`, and grace-period-guarded orphan sweeps.
  final int maxUserAttachmentBytes;

  /// How long an unreferenced blob on disk is protected before orphan GC may
  /// reclaim it (default 1 hour).
  final Duration attachmentOrphanGracePeriod;

  /// How often `AppServer.serve()` runs a global orphan-blob sweep (default 6
  /// hours). Set to `Duration.zero` (`0`) to disable the background timer.
  final Duration attachmentOrphanSweepInterval;

  /// Open self-registration (`POST /auth/register`) is closed by default so a
  /// public deployment cannot be abused for unlimited accounts or argon2 load.
  final bool allowOpenRegister;

  /// Reverse-proxy IPs or CIDR blocks allowed to supply `X-Forwarded-For` for
  /// rate-limit bucketing. Empty by default (always use the connection peer IP).
  final List<String> trustedProxies;

  /// Global and per-user caps for open `GET /sync/stream` SSE connections.
  final int sseMaxConnections;
  final int sseMaxConnectionsPerUser;

  /// Per-IP sliding-window rate limits for anonymous auth and DCR endpoints.
  final RateLimitRule rateLimitRegister;
  final RateLimitRule rateLimitLogin;
  final RateLimitRule rateLimitRefresh;
  final RateLimitRule rateLimitOauthRegister;
}

int _positiveInt(Map<String, String> env, String key, int fallback) {
  final parsed = int.tryParse(env[key] ?? '');
  return parsed != null && parsed > 0 ? parsed : fallback;
}

int _nonNegativeInt(Map<String, String> env, String key, int fallback) {
  final parsed = int.tryParse(env[key] ?? '');
  return parsed != null && parsed >= 0 ? parsed : fallback;
}
