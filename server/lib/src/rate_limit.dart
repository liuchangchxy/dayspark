import 'dart:collection';
import 'dart:io';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:shelf/shelf.dart';

import 'http.dart';

/// Conservative single-user-friendly defaults for anonymous endpoints and
/// concurrent SSE streams. Every value can be overridden via environment
/// variables (see `Config.fromEnv` and `docs/DEPLOY.md`).
const RateLimitRule defaultRegisterRateLimit = RateLimitRule(
  limit: 5,
  window: Duration(hours: 1),
);
const RateLimitRule defaultLoginRateLimit = RateLimitRule(
  limit: 10,
  window: Duration(minutes: 1),
);
const RateLimitRule defaultRefreshRateLimit = RateLimitRule(
  limit: 30,
  window: Duration(minutes: 1),
);
const RateLimitRule defaultOauthRegisterRateLimit = RateLimitRule(
  limit: 5,
  window: Duration(minutes: 1),
);

const int defaultSseMaxConnections = 100;
const int defaultSseMaxConnectionsPerUser = 5;

class RateLimitRule {
  const RateLimitRule({required this.limit, required this.window});

  final int limit;
  final Duration window;
}

class RateLimitDecision {
  const RateLimitDecision({
    required this.allowed,
    required this.retryAfterSeconds,
  });

  final bool allowed;
  final int retryAfterSeconds;
}

class _BucketEntry {
  _BucketEntry(this.window);

  final Duration window;
  final Queue<DateTime> timestamps = Queue<DateTime>();
}

/// In-memory per-(bucket, key) sliding-window rate limiter.
///
/// The clock is injectable so tests stay deterministic without sleeping.
/// Keys are bounded by [maxKeys] to prevent unbounded memory growth under
/// spoofed source addresses.
class SlidingWindowLimiter {
  SlidingWindowLimiter({
    DateTime Function()? clock,
    this.maxKeys = 10000,
    this.pruneEvery = 256,
  }) : _clock = clock ?? _utcNow;

  final DateTime Function() _clock;
  final int maxKeys;
  final int pruneEvery;

  final Map<String, _BucketEntry> _buckets = {};
  int _checks = 0;

  static DateTime _utcNow() => DateTime.now().toUtc();

  int get trackedKeyCount => _buckets.length;

  RateLimitDecision check(String bucket, String key, RateLimitRule rule) {
    final now = _clock();
    _checks++;
    if (pruneEvery > 0 && _checks % pruneEvery == 0) {
      _pruneExpired(now);
    }
    if (rule.limit <= 0) {
      final retryAfter = rule.window.inSeconds > 0 ? rule.window.inSeconds : 1;
      return RateLimitDecision(allowed: false, retryAfterSeconds: retryAfter);
    }

    final composite = '$bucket\x00$key';
    var entry = _buckets[composite];
    if (entry == null) {
      if (_buckets.length >= maxKeys) {
        _pruneExpired(now);
      }
      if (_buckets.length >= maxKeys && _buckets.isNotEmpty) {
        _buckets.remove(_buckets.keys.first);
      }
      entry = _BucketEntry(rule.window);
      _buckets[composite] = entry;
    }

    final cutoff = now.subtract(rule.window);
    while (entry.timestamps.isNotEmpty && !entry.timestamps.first.isAfter(cutoff)) {
      entry.timestamps.removeFirst();
    }

    if (entry.timestamps.length >= rule.limit) {
      final waitMs = entry.timestamps.first
          .add(rule.window)
          .difference(now)
          .inMilliseconds;
      final retryAfter = waitMs <= 0 ? 1 : (waitMs + 999) ~/ 1000;
      return RateLimitDecision(allowed: false, retryAfterSeconds: retryAfter);
    }

    entry.timestamps.addLast(now);
    return const RateLimitDecision(allowed: true, retryAfterSeconds: 0);
  }

  void _pruneExpired(DateTime now) {
    _buckets.removeWhere((_, entry) {
      final cutoff = now.subtract(entry.window);
      while (entry.timestamps.isNotEmpty &&
          !entry.timestamps.first.isAfter(cutoff)) {
        entry.timestamps.removeFirst();
      }
      return entry.timestamps.isEmpty;
    });
  }
}

/// Resolves the caller's IP for rate-limit bucketing.
///
/// Prefers the first segment of `X-Forwarded-For` (assuming a trusted reverse
/// proxy sets/prepends it), then falls back to `shelf.io.connection_info`,
/// and finally `'unknown'` so callers without either share one bucket.
String clientIp(Request request) {
  final forwarded = request.headers['x-forwarded-for'];
  if (forwarded != null && forwarded.isNotEmpty) {
    final first = forwarded.split(',').first.trim();
    if (first.isNotEmpty) {
      return first;
    }
  }
  final info = request.context['shelf.io.connection_info'];
  if (info is HttpConnectionInfo) {
    final address = info.remoteAddress.address;
    if (address.isNotEmpty) {
      return address;
    }
  }
  return 'unknown';
}

String _normalizePath(String rawPath) {
  var path = rawPath.startsWith('/') ? rawPath : '/$rawPath';
  while (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return path;
}

/// Shelf middleware enforcing per-IP sliding-window limits on selected
/// `'METHOD /path'` routes. Over-limit requests return HTTP 429 with the
/// standard `{"error":{"code":"rate_limited","message":...}}` envelope and
/// a `Retry-After` header in seconds.
Middleware rateLimitMiddleware({
  required SlidingWindowLimiter limiter,
  required Map<String, RateLimitRule> rules,
}) {
  return (Handler inner) => (Request request) async {
    final routeKey =
        '${request.method.toUpperCase()} ${_normalizePath(request.url.path)}';
    final rule = rules[routeKey];
    if (rule != null) {
      final decision = limiter.check(routeKey, clientIp(request), rule);
      if (!decision.allowed) {
        return jsonError(
          429,
          errRateLimited,
          'too many requests; retry after ${decision.retryAfterSeconds}s',
        ).change(headers: {'retry-after': '${decision.retryAfterSeconds}'});
      }
    }
    return inner(request);
  };
}
