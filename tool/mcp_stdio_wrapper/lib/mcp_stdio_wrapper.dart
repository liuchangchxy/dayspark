import 'dart:async';
import 'dart:convert';
import 'dart:io';

// MCP stdio transport is newline-delimited JSON (one JSON-RPC message per
// line) — NOT LSP-style Content-Length framing. Codex/Claude clients speak
// NDJSON on stdio, so the bridge reads lines and writes lines.
//
// initialize is proxied like any other message (no local serverInfo cache):
// the Streamable HTTP endpoint is stateless, so one POST per message keeps
// the bridge dumb and can never serve a stale serverInfo.

const int exitConfig = 78;

// JSON-RPC application-defined error: transport/HTTP failures are wrapped
// in this shape so clients render a proper error instead of hanging on a
// request that will never get a response.
const int rpcInternalError = -32002;

class HttpPostResult {
  const HttpPostResult(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

typedef HttpPoster = Future<HttpPostResult> Function(String body);
typedef BearerPoster =
    Future<HttpPostResult> Function(String token, String body);
typedef RefreshPoster = Future<HttpPostResult> Function(Uri uri, String body);

/// Clear, user-actionable terminal auth failure. The bridge surfaces the
/// message as-is instead of wrapping it in an opaque internal-error shape.
class SessionExpiredException implements Exception {
  SessionExpiredException([this.message = 'session expired — run dayspark login']);

  final String message;

  @override
  String toString() => message;
}

// Credentials are written by `dayspark login` (see tool/dayspark_cli). The
// wrapper reads the same file so it can rotate tokens without the user
// pasting a static bearer token into every client config.
const String _malformedCredentials = 'malformed credentials file — run dayspark login';

String? credentialsFilePath(Map<String, String> env) {
  final explicit = env['DAYSPARK_CREDENTIALS_PATH'];
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final home = env['DAYSPARK_HOME'];
  if (home != null && home.isNotEmpty) return '$home/credentials.json';
  final userHome = env['HOME'];
  if (userHome != null && userHome.isNotEmpty) {
    return '$userHome/.dayspark/credentials.json';
  }
  final profile = env['USERPROFILE'];
  if (profile != null && profile.isNotEmpty) {
    return '$profile/.dayspark/credentials.json';
  }
  return null;
}

class McpCredentials {
  const McpCredentials({required this.accessToken, this.refreshToken});

  final String accessToken;
  final String? refreshToken;
}

Future<McpCredentials> loadCredentialsFile(String path) async {
  final text = await File(path).readAsString();
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const FormatException(_malformedCredentials);
  }
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException(_malformedCredentials);
  }
  final accessToken = decoded['accessToken'];
  if (accessToken is! String || accessToken.isEmpty) {
    throw const FormatException(_malformedCredentials);
  }
  final refreshToken = decoded['refreshToken'];
  return McpCredentials(
    accessToken: accessToken,
    refreshToken: refreshToken is String && refreshToken.isNotEmpty
        ? refreshToken
        : null,
  );
}

// Temp file in the same directory + rename so a crash can never leave a
// half-written credentials file. Permissions stay owner-only on POSIX.
Future<void> writeCredentialsAtomically(
  String path,
  Map<String, dynamic> data,
) async {
  final target = File(path);
  await target.parent.create(recursive: true);
  final tmp = File('$path.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    await tmp.writeAsString(jsonEncode(data), flush: true);
    if (!Platform.isWindows) {
      final chmod = await Process.run('chmod', <String>['600', tmp.path]);
      if (chmod.exitCode != 0) {
        throw FileSystemException(
          'failed to restrict permissions on ${tmp.path}',
        );
      }
    }
    await tmp.rename(path);
  } on Object {
    try {
      if (await tmp.exists()) await tmp.delete();
    } on Object {
      // Best-effort cleanup; the original error matters more.
    }
    rethrow;
  }
}

/// Where the DaySpark desktop app publishes its loopback MCP endpoint
/// (`local_mcp.json` with url + per-launch token). Same home precedence as
/// the credentials file.
String? localDiscoveryFilePath(Map<String, String> env) {
  final explicit = env['DAYSPARK_LOCAL_MCP_DISCOVERY'];
  if (explicit != null && explicit.isNotEmpty) return explicit;
  final home = env['DAYSPARK_HOME'];
  if (home != null && home.isNotEmpty) return '$home/local_mcp.json';
  final userHome = env['HOME'];
  if (userHome != null && userHome.isNotEmpty) {
    return '$userHome/.dayspark/local_mcp.json';
  }
  final profile = env['USERPROFILE'];
  if (profile != null && profile.isNotEmpty) {
    return '$profile/.dayspark/local_mcp.json';
  }
  return null;
}

/// Transport header that scopes a DaySpark MCP request to one space.
const String spaceHeader = 'x-dayspark-space';

/// Built-in fallback space used when no explicit space can be derived.
const String personalSpaceSlug = 'personal';

/// Normalizes a space identifier into the slug stored on space records.
/// Mirrors `normalizeSpaceSlug` in dayspark_contracts.
String? normalizeSpaceSlug(String raw) {
  var slug = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  if (slug.isEmpty) return null;
  if (slug.length > 48) {
    slug = slug.substring(0, 48).replaceAll(RegExp(r'[-.]+$'), '');
  }
  return slug.isEmpty ? null : slug;
}

String _directoryName(Directory dir) {
  final normalized = dir.path.replaceAll('\\', '/');
  final trimmed = normalized.replaceAll(RegExp(r'/+$'), '');
  final index = trimmed.lastIndexOf('/');
  final name = index < 0 ? trimmed : trimmed.substring(index + 1);
  return RegExp(r'^[A-Za-z]:$').hasMatch(name) ? '' : name;
}

bool _existsOnDisk(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound;

String? _readTextOnDisk(String path) {
  try {
    return File(path).readAsStringSync();
  } on Object {
    return null;
  }
}

String? _normalizeMarkerText(String? text) {
  if (text == null) return null;
  final line = text.split(RegExp(r'\r?\n')).map((l) => l.trim()).firstWhere(
        (l) => l.isNotEmpty,
        orElse: () => '',
      );
  if (line.isEmpty) return null;
  return normalizeSpaceSlug(line);
}

/// Derives the calling space from the agent's working directory.
///
/// Explicit configuration wins: `DAYSPARK_SPACE` (legacy fallback
/// `DAYSPARK_PROJECT`), then the nearest `.dayspark-space` or legacy
/// `.dayspark/project` marker file. Otherwise the nearest enclosing git root
/// or common project manifest names a space. A plain directory with none of
/// those falls back to `personal`; DaySpark never invents a project space
/// from an arbitrary folder name.
String resolveSpaceSlug({
  required Map<String, String> env,
  required String cwd,
  bool Function(String path)? exists,
  String? Function(String path)? readText,
}) {
  final override = (env['DAYSPARK_SPACE']?.trim().isNotEmpty ?? false)
      ? env['DAYSPARK_SPACE']!.trim()
      : env['DAYSPARK_PROJECT']?.trim();
  if (override != null && override.isNotEmpty) {
    return normalizeSpaceSlug(override) ?? personalSpaceSlug;
  }
  final check = exists ?? _existsOnDisk;
  final read = readText ?? _readTextOnDisk;
  final start = Directory(cwd).absolute;
  final separator = Platform.pathSeparator;

  var current = start;
  while (true) {
    for (final marker in <String>['.dayspark-space', '.dayspark/project']) {
      final path = '${current.path}$separator$marker';
      if (check(path)) {
        final slug = _normalizeMarkerText(read(path));
        if (slug != null) return slug;
      }
    }
    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }

  current = start;
  while (true) {
    if (check('${current.path}$separator.git')) {
      return normalizeSpaceSlug(_directoryName(current)) ?? personalSpaceSlug;
    }
    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }

  const markers = <String>[
    'pubspec.yaml',
    'package.json',
    'Cargo.toml',
    'go.mod',
    'pyproject.toml',
  ];
  current = start;
  while (true) {
    for (final marker in markers) {
      if (check('${current.path}$separator$marker')) {
        return normalizeSpaceSlug(_directoryName(current)) ?? personalSpaceSlug;
      }
    }
    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }

  return personalSpaceSlug;
}

typedef LocalBearerPoster =
    Future<HttpPostResult> Function(Uri url, String token, String body);

/// Talks to the desktop app's built-in loopback MCP server.
///
/// Discovery is re-read for every message so an app restart (new port and
/// token) heals on the next call without restarting the agent client.
class LocalDiscoveryPoster {
  LocalDiscoveryPoster({
    required this.discoveryPath,
    required this.postWithToken,
    this.readFile,
    this.startupWait = const Duration(seconds: 3),
    this.retryDelay = const Duration(milliseconds: 250),
  });

  final String discoveryPath;
  final LocalBearerPoster postWithToken;
  final Future<String> Function(String path)? readFile;
  final Duration startupWait;
  final Duration retryDelay;

  Future<String> _readText() async {
    final reader = readFile;
    if (reader != null) return reader(discoveryPath);
    return File(discoveryPath).readAsString();
  }

  Future<Map<String, dynamic>> _readDiscovery({required bool wait}) async {
    final deadline = DateTime.now().add(startupWait);
    while (true) {
      try {
        final decoded = jsonDecode(await _readText());
        if (decoded is Map<String, dynamic>) {
          final url = decoded['url'];
          final token = decoded['token'];
          if (url is String &&
              url.isNotEmpty &&
              token is String &&
              token.isNotEmpty) {
            return decoded;
          }
        }
      } on Object {
        // Missing or half-written file; retry while the app starts up.
      }
      if (!wait || DateTime.now().isAfter(deadline)) {
        throw StateError(
          'DaySpark desktop app is not running: no local MCP endpoint at '
          '$discoveryPath. Start DaySpark and retry.',
        );
      }
      await Future<void>.delayed(retryDelay);
    }
  }

  Future<HttpPostResult> _send(Map<String, dynamic> discovery, String body) {
    return postWithToken(
      Uri.parse(discovery['url'] as String),
      discovery['token'] as String,
      body,
    );
  }

  Future<HttpPostResult> post(String body) async {
    final discovery = await _readDiscovery(wait: true);
    try {
      final result = await _send(discovery, body);
      if (result.statusCode != 401 && result.statusCode != 404) {
        return result;
      }
      // The app may have restarted with a fresh token/port between reading
      // the file and sending. Re-read once; only retry when it really moved.
      final fresh = await _readDiscovery(wait: false);
      if (fresh['url'] == discovery['url'] &&
          fresh['token'] == discovery['token']) {
        throw StateError(
          'DaySpark desktop app rejected the local MCP token '
          '(HTTP ${result.statusCode}). Restart DaySpark and retry.',
        );
      }
      return await _send(fresh, body);
    } on StateError {
      rethrow;
    } on Object catch (error) {
      // Connection refused usually means the app just restarted on a new
      // port; re-read the discovery file and retry once.
      Map<String, dynamic>? fresh;
      try {
        fresh = await _readDiscovery(wait: false);
      } on StateError {
        fresh = null;
      }
      if (fresh != null &&
          fresh['url'] != discovery['url'] &&
          fresh['token'] != discovery['token']) {
        return _send(fresh, body);
      }
      throw StateError(
        'DaySpark desktop app is not reachable at ${discovery['url']} '
        '($error). Start DaySpark and retry.',
      );
    }
  }
}

String? envError(Map<String, String> env) {
  if (env['DAYSPARK_MCP_LOCAL'] == '1') return null;
  final url = env['DAYSPARK_MCP_URL'];
  if (url == null || url.isEmpty) {
    final discovery = localDiscoveryFilePath(env);
    if (discovery != null && File(discovery).existsSync()) return null;
    return 'DAYSPARK_MCP_URL is required (full /mcp endpoint URL), or set '
        'DAYSPARK_MCP_LOCAL=1 to use the DaySpark desktop app';
  }
  final token = env['DAYSPARK_MCP_TOKEN'];
  if (token != null && token.isNotEmpty) {
    return null;
  }
  final path = credentialsFilePath(env);
  if (path != null && File(path).existsSync()) {
    return null;
  }
  return 'DAYSPARK_MCP_TOKEN or a credentials file from dayspark login is '
      'required${path != null ? ' ($path)' : ''}';
}

/// Posts JSON-RPC frames with a bearer token and transparently rotates the
/// token once when the endpoint answers 401 and a refresh token is known.
///
/// Concurrent 401s share one in-flight refresh (single-flight); the rotated
/// pair is written back to the credentials file before the request is
/// retried once. A failed refresh throws [SessionExpiredException] and never
/// loops. Without a refresh token (static `DAYSPARK_MCP_TOKEN` mode) a 401
/// is returned unchanged.
class RefreshingPoster {
  RefreshingPoster({
    required Uri endpoint,
    required BearerPoster postWithToken,
    required RefreshPoster postRefresh,
    required String accessToken,
    String? refreshToken,
    String? credentialsPath,
  }) : _endpoint = endpoint,
       _postWithToken = postWithToken,
       _postRefresh = postRefresh,
       _accessToken = accessToken,
       _refreshToken = refreshToken,
       _credentialsPath = credentialsPath;

  final Uri _endpoint;
  final BearerPoster _postWithToken;
  final RefreshPoster _postRefresh;
  final String? _credentialsPath;

  String _accessToken;
  String? _refreshToken;
  Future<void>? _refreshInFlight;

  String get accessToken => _accessToken;

  Uri get refreshUrl => Uri.parse('${_endpoint.origin}/auth/refresh');

  Future<HttpPostResult> post(String body) async {
    final usedToken = _accessToken;
    final result = await _postWithToken(usedToken, body);
    if (result.statusCode != 401 || _refreshToken == null) {
      return result;
    }
    // Another in-flight request may already have rotated the token while
    // this one was on the wire; retry with the fresh token without a second
    // refresh.
    if (_accessToken == usedToken) {
      await _refresh();
    }
    final retried = await _postWithToken(_accessToken, body);
    if (retried.statusCode == 401) {
      throw SessionExpiredException();
    }
    return retried;
  }

  Future<void> _refresh() {
    final inFlight = _refreshInFlight;
    if (inFlight != null) return inFlight;
    final future = _performRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<void> _performRefresh() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) {
      throw SessionExpiredException();
    }
    final HttpPostResult response;
    try {
      response = await _postRefresh(
        refreshUrl,
        jsonEncode(<String, Object?>{'refreshToken': refreshToken}),
      );
    } on Object catch (error) {
      throw SessionExpiredException(
        'token refresh failed ($error) — run dayspark login',
      );
    }
    if (response.statusCode != 200) {
      throw SessionExpiredException();
    }
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map<String, dynamic>) decoded = raw;
    } on FormatException {
      decoded = null;
    }
    final rotatedAccess = decoded?['accessToken'];
    final rotatedRefresh = decoded?['refreshToken'];
    if (rotatedAccess is! String ||
        rotatedAccess.isEmpty ||
        rotatedRefresh is! String ||
        rotatedRefresh.isEmpty) {
      throw SessionExpiredException(
        'malformed refresh response — run dayspark login',
      );
    }
    _accessToken = rotatedAccess;
    _refreshToken = rotatedRefresh;
    await _persistCredentials();
  }

  Future<void> _persistCredentials() async {
    final path = _credentialsPath;
    if (path == null) return;
    var data = <String, dynamic>{};
    final file = File(path);
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          data = decoded;
        }
      }
    } on Object {
      data = <String, dynamic>{};
    }
    data['accessToken'] = _accessToken;
    data['refreshToken'] = _refreshToken;
    await writeCredentialsAtomically(path, data);
  }
}

Map<String, Object?>? _tryDecode(String text) {
  try {
    final decoded = jsonDecode(text);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

Map<String, Object?> _rpcError(Object? id, String message, [Object? data]) =>
    <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      'error': <String, Object?>{
        'code': rpcInternalError,
        'message': message,
        if (data != null) 'data': data,
      },
    };

bool _isJsonRpcEnvelope(Map<String, Object?> body) =>
    body['jsonrpc'] == '2.0';

Future<void> runBridge({
  required Stream<String> lines,
  required void Function(String line) writeLine,
  required HttpPoster post,
}) async {
  await for (final raw in lines) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final decoded = _tryDecode(line);
    if (decoded == null) {
      // Without a parseable id there is no request to answer; surfacing the
      // garbage on stderr keeps stdout a pure JSON-RPC channel.
      stderr.writeln('mcp_stdio_wrapper: dropped non-JSON stdin line');
      continue;
    }
    final id = decoded['id'];
    final isRequest = id is String || id is int;

    HttpPostResult result;
    try {
      result = await post(line);
    } on SessionExpiredException catch (e) {
      if (isRequest) {
        writeLine(jsonEncode(_rpcError(id, e.message)));
      } else {
        stderr.writeln('mcp_stdio_wrapper: notification failed: ${e.message}');
      }
      continue;
    } on Object catch (e) {
      if (isRequest) {
        writeLine(
          jsonEncode(_rpcError(id, 'internal error: ${e.runtimeType}: $e')),
        );
      } else {
        stderr.writeln('mcp_stdio_wrapper: notification failed: $e');
      }
      continue;
    }

    // Notifications (no id) expect 202/empty — never emit a response line.
    if (!isRequest) continue;

    final body = result.body.trim();
    final envelope = body.isEmpty ? null : _tryDecode(body);
    if (envelope != null && _isJsonRpcEnvelope(envelope)) {
      writeLine(body);
      continue;
    }
    if (result.statusCode >= 200 && result.statusCode < 300 && body.isEmpty) {
      writeLine(
        jsonEncode(_rpcError(id, 'internal error: empty response to request')),
      );
      continue;
    }
    writeLine(
      jsonEncode(
        _rpcError(
          id,
          'internal error: HTTP ${result.statusCode}',
          <String, Object?>{
            'status': result.statusCode,
            'body': body.length > 512 ? '${body.substring(0, 512)}…' : body,
          },
        ),
      ),
    );
  }
}
