import 'dart:async';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';

import 'src/attachments/attachment_store.dart';
import 'src/auth.dart';
import 'src/config.dart';
import 'src/db.dart';
import 'src/http.dart';
import 'src/mcp/endpoint.dart';
import 'src/oauth/as.dart';
import 'src/oauth/middleware.dart';
import 'src/rate_limit.dart';
import 'src/routes/attachments.dart';
import 'src/routes/auth.dart';
import 'src/routes/devices.dart';
import 'src/routes/health.dart';
import 'src/routes/stream.dart';
import 'src/routes/sync.dart';

export 'package:shelf/shelf.dart' show Handler, Request, Response;

export 'src/attachments/attachment_store.dart';
export 'src/auth.dart';
export 'src/config.dart';
export 'src/data/record_query.dart';
export 'src/data/record_writer.dart';
export 'src/data/rrule_window.dart';
export 'src/db.dart';
export 'src/http.dart';
export 'src/mcp/endpoint.dart';
export 'src/mcp/resources.dart';
export 'src/mcp/schemas.dart';
export 'src/mcp/tools.dart';
export 'src/oauth/as.dart';
export 'src/oauth/consent.dart';
export 'src/oauth/middleware.dart';
export 'src/rate_limit.dart';
export 'src/sync/lww.dart';

// OAuth POST endpoints run Argon2id verification: the consent form verifies
// the user password (or burns a dummy hash for unknown emails), and the token
// and revoke endpoints verify confidential client secrets. GET /oauth/authorize
// issues one-time CSRF tokens stored in a bounded 1024-entry map. Per-IP limits
// keep anonymous callers from forcing unbounded hashing work or evicting
// legitimate users' CSRF tokens.
const RateLimitRule defaultOauthAuthorizeGetRateLimit = RateLimitRule(
  limit: 30,
  window: Duration(minutes: 1),
);
const RateLimitRule defaultOauthAuthorizeRateLimit = RateLimitRule(
  limit: 10,
  window: Duration(minutes: 1),
);
const RateLimitRule defaultOauthTokenRateLimit = RateLimitRule(
  limit: 30,
  window: Duration(minutes: 1),
);
const RateLimitRule defaultOauthRevokeRateLimit = RateLimitRule(
  limit: 30,
  window: Duration(minutes: 1),
);

class AppServer {
  AppServer(
    this.config, {
    AppDatabase? database,
    DateTime Function()? clock,
  }) : db = database ?? AppDatabase(openDatabase(config.dbPath)),
       rateLimiter = SlidingWindowLimiter(clock: clock),
       streamHub = StreamHub(
         maxConnections: config.sseMaxConnections,
         maxConnectionsPerUser: config.sseMaxConnectionsPerUser,
       ) {
    auth = Auth(config, db);
    attachments = AttachmentStore(
      db: db,
      storageDir: config.attachmentDir,
      maxUserBytes: config.maxUserAttachmentBytes,
      orphanGracePeriod: config.attachmentOrphanGracePeriod,
      clock: clock,
    );
    mcp = McpEndpoint(db: db, auth: auth, notifySeq: _notifySeq);
    // Real mcp:read/mcp:write gate (fail-closed default in the endpoint is
    // replaced here so no AppServer can ship with an open scope seam).
    mcp.scopeChecker = mcpScopeGate;
  }

  final Config config;
  final AppDatabase db;
  late final Auth auth;
  late final AttachmentStore attachments;

  Timer? _attachmentSweepTimer;
  bool _attachmentSweepRunning = false;

  // MCP endpoint (POST /mcp). Exposed so Task 3 can inject the OAuth scope
  // gate: app.mcp.scopeChecker = myChecker before the first request.
  late final McpEndpoint mcp;

  // In-memory per-IP sliding-window rate limiter for anonymous endpoints.
  final SlidingWindowLimiter rateLimiter;

  // Per-user registry of open GET /sync/stream connections (SSE invalidation).
  final StreamHub streamHub;

  // Optional external observer seam for seq advances; the SSE streamHub is
  // always wired regardless of whether this is set.
  void Function(String userId, int seq)? onSeqAdvanced;

  void _notifySeq(String userId, int seq) {
    streamHub.broadcast(userId, seq);
    onSeqAdvanced?.call(userId, seq);
  }

  late final Handler handler = _buildHandler();

  Handler _buildHandler() {
    final router = Router();
    registerHealthRoutes(router, config: config);
    registerAuthRoutes(router, db: db, auth: auth);
    registerOauthRoutes(router, db: db, auth: auth);
    registerDeviceRoutes(router, db: db, auth: auth);
    registerAttachmentRoutes(
      router,
      db: db,
      auth: auth,
      attachments: attachments,
    );
    registerSyncRoutes(
      router,
      db: db,
      auth: auth,
      notifySeq: _notifySeq,
      attachments: attachments,
    );
    registerStreamRoutes(
      router,
      db: db,
      auth: auth,
      hub: streamHub,
      heartbeat: config.sseHeartbeat,
    );
    router.post('/mcp', mcp.handle);
    final rateLimits = rateLimitMiddleware(
      limiter: rateLimiter,
      trustedProxies: config.trustedProxies,
      rules: {
        'POST /auth/register': config.rateLimitRegister,
        'POST /auth/login': config.rateLimitLogin,
        'POST /auth/refresh': config.rateLimitRefresh,
        'POST /oauth/register': config.rateLimitOauthRegister,
        'GET /oauth/authorize': defaultOauthAuthorizeGetRateLimit,
        'POST /oauth/authorize': defaultOauthAuthorizeRateLimit,
        'POST /oauth/token': defaultOauthTokenRateLimit,
        'POST /oauth/revoke': defaultOauthRevokeRateLimit,
      },
    );
    return const Pipeline()
        .addMiddleware(logRequests())
        .addMiddleware(catchApiErrors())
        .addMiddleware(rateLimits)
        .addHandler(router.call);
  }

  Future<HttpServer> serve() async {
    final server = await shelf_io.serve(
      handler,
      InternetAddress.anyIPv4,
      config.port,
    );
    if (config.attachmentOrphanSweepInterval > Duration.zero) {
      _attachmentSweepTimer = Timer.periodic(
        config.attachmentOrphanSweepInterval,
        (_) => _runPeriodicAttachmentSweep(),
      );
    }
    stdout.writeln(
      'dayspark server listening on :${server.port} (db: ${config.dbPath})',
    );
    return server;
  }

  Future<void> _runPeriodicAttachmentSweep() async {
    if (_attachmentSweepRunning) return;
    _attachmentSweepRunning = true;
    try {
      await attachments.sweepAllUsers();
    } catch (e) {
      stderr.writeln('attachment orphan sweep failed: $e');
    } finally {
      _attachmentSweepRunning = false;
    }
  }

  Future<void> close() {
    _attachmentSweepTimer?.cancel();
    _attachmentSweepTimer = null;
    streamHub.closeAll();
    return db.close();
  }
}
