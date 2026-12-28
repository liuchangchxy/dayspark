import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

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

/// A single trusted reverse-proxy IP address or CIDR block.
class TrustedProxy {
  TrustedProxy._(this._bytes, this._prefixLength);

  factory TrustedProxy.parse(String spec) {
    final trimmed = spec.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('trusted proxy entry must not be empty');
    }
    final parts = trimmed.split('/');
    if (parts.length > 2) {
      throw FormatException('invalid trusted proxy "$spec"');
    }
    final addr = InternetAddress.tryParse(parts[0].trim());
    if (addr == null) {
      throw FormatException('invalid trusted proxy IP "$spec"');
    }
    var bytes = addr.rawAddress;
    final rawMaxPrefix = bytes.length * 8;
    var prefixLength = rawMaxPrefix;
    if (parts.length == 2) {
      final prefixText = parts[1].trim();
      if (!RegExp(r'^\d+$').hasMatch(prefixText)) {
        throw FormatException('invalid trusted proxy CIDR "$spec"');
      }
      prefixLength = int.parse(prefixText);
      if (prefixLength < 0 || prefixLength > rawMaxPrefix) {
        throw FormatException('trusted proxy prefix out of range "$spec"');
      }
    }
    if (_isIpv4MappedIpv6(bytes) && prefixLength >= 96) {
      bytes = Uint8List.fromList(bytes.sublist(12, 16));
      prefixLength -= 96;
    }
    return TrustedProxy._(bytes, prefixLength);
  }

  final Uint8List _bytes;
  final int _prefixLength;

  bool matches(String ip) {
    final candidate = _normalizeAddressBytes(ip);
    if (candidate == null || candidate.length != _bytes.length) {
      return false;
    }
    final fullBytes = _prefixLength ~/ 8;
    for (var i = 0; i < fullBytes; i++) {
      if (candidate[i] != _bytes[i]) {
        return false;
      }
    }
    final remainingBits = _prefixLength % 8;
    if (remainingBits > 0) {
      final mask = (0xff << (8 - remainingBits)) & 0xff;
      if ((candidate[fullBytes] & mask) != (_bytes[fullBytes] & mask)) {
        return false;
      }
    }
    return true;
  }
}

bool _isIpv4MappedIpv6(Uint8List bytes) {
  if (bytes.length != 16) {
    return false;
  }
  for (var i = 0; i < 10; i++) {
    if (bytes[i] != 0) {
      return false;
    }
  }
  return bytes[10] == 0xff && bytes[11] == 0xff;
}

Uint8List? _normalizeAddressBytes(String raw) {
  final addr = InternetAddress.tryParse(raw.trim());
  if (addr == null) {
    return null;
  }
  final bytes = addr.rawAddress;
  if (_isIpv4MappedIpv6(bytes)) {
    return Uint8List.sublistView(bytes, 12, 16);
  }
  return bytes;
}

/// Parses a comma-separated `TRUSTED_PROXIES` environment variable value into
/// validated IP/CIDR entries. Empty or whitespace-only input returns `const []`.
List<String> parseTrustedProxies(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return const [];
  }
  final entries = <String>[];
  for (final part in raw.split(',')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) {
      continue;
    }
    TrustedProxy.parse(trimmed);
    entries.add(trimmed);
  }
  return List<String>.unmodifiable(entries);
}

bool _isTrustedProxy(String ip, List<TrustedProxy> trustedProxies) {
  for (final proxy in trustedProxies) {
    if (proxy.matches(ip)) {
      return true;
    }
  }
  return false;
}

/// Resolves the caller's IP for rate-limit bucketing.
///
/// Always uses `shelf.io.connection_info` directly unless [trustedProxies] is
/// non-empty and the direct peer IP matches a configured trusted proxy. Only
/// then is `X-Forwarded-For` inspected (right-to-left, skipping trusted hops,
/// failing closed to the direct peer IP on missing or malformed entries).
/// Falls back to `'unknown'` when connection info is unavailable.
String clientIp(
  Request request, {
  List<TrustedProxy> trustedProxies = const [],
}) {
  final info = request.context['shelf.io.connection_info'];
  final peerIp =
      info is HttpConnectionInfo ? info.remoteAddress.address.trim() : '';
  if (peerIp.isEmpty) {
    return 'unknown';
  }
  if (trustedProxies.isEmpty || !_isTrustedProxy(peerIp, trustedProxies)) {
    return peerIp;
  }
  final forwarded = request.headers['x-forwarded-for'];
  if (forwarded == null || forwarded.trim().isEmpty) {
    return peerIp;
  }
  final segments = forwarded
      .split(',')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);
  if (segments.isEmpty) {
    return peerIp;
  }
  String? lastTrusted;
  for (var i = segments.length - 1; i >= 0; i--) {
    final candidate = segments[i];
    if (_normalizeAddressBytes(candidate) == null) {
      return peerIp;
    }
    if (!_isTrustedProxy(candidate, trustedProxies)) {
      return candidate;
    }
    lastTrusted = candidate;
  }
  return lastTrusted ?? peerIp;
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
  List<String> trustedProxies = const [],
}) {
  final parsedProxies = trustedProxies
      .map(TrustedProxy.parse)
      .toList(growable: false);
  return (Handler inner) => (Request request) async {
    final routeKey =
        '${request.method.toUpperCase()} ${_normalizePath(request.url.path)}';
    final rule = rules[routeKey];
    if (rule != null) {
      final key = clientIp(request, trustedProxies: parsedProxies);
      final decision = limiter.check(routeKey, key, rule);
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
