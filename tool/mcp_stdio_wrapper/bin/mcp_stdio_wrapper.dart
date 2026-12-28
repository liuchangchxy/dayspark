import 'dart:convert';
import 'dart:io';

import 'package:mcp_stdio_wrapper/mcp_stdio_wrapper.dart';

Future<void> main() async {
  final env = Platform.environment;
  final error = envError(env);
  if (error != null) {
    stderr.writeln('mcp_stdio_wrapper: $error');
    exit(exitConfig);
  }
  final client = HttpClient();
  final spaceSlug = resolveSpaceSlug(env: env, cwd: Directory.current.path);

  Future<HttpPostResult> postTo(Uri url, String? token, String body) async {
    final request = await client.postUrl(url);
    request.headers.contentType = ContentType.json;
    if (token != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    request.headers.set(spaceHeader, spaceSlug);
    final bytes = utf8.encode(body);
    request.headers.contentLength = bytes.length;
    request.add(bytes);
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    return HttpPostResult(response.statusCode, text);
  }

  final lines = stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter());

  final rawUrl = env['DAYSPARK_MCP_URL'];
  final localMode =
      env['DAYSPARK_MCP_LOCAL'] == '1' || rawUrl == null || rawUrl.isEmpty;
  if (localMode) {
    final discoveryPath = localDiscoveryFilePath(env);
    if (discoveryPath == null) {
      stderr.writeln(
        'mcp_stdio_wrapper: cannot locate local MCP discovery file '
        '(set DAYSPARK_LOCAL_MCP_DISCOVERY or DAYSPARK_HOME)',
      );
      exit(exitConfig);
    }
    final localPoster = LocalDiscoveryPoster(
      discoveryPath: discoveryPath,
      postWithToken: (Uri url, String token, String body) =>
          postTo(url, token, body),
    );
    await runBridge(
      lines: lines,
      writeLine: (String line) => stdout.writeln(line),
      post: localPoster.post,
    );
    await stdout.flush();
    client.close(force: true);
    return;
  }

  final endpoint = Uri.parse(rawUrl);
  final staticToken = env['DAYSPARK_MCP_TOKEN'];
  String accessToken;
  String? refreshToken;
  String? credentialsPath;
  if (staticToken != null && staticToken.isNotEmpty) {
    accessToken = staticToken;
  } else {
    credentialsPath = credentialsFilePath(env)!;
    final McpCredentials credentials;
    try {
      credentials = await loadCredentialsFile(credentialsPath);
    } on Object catch (e) {
      stderr.writeln('mcp_stdio_wrapper: $e');
      exit(exitConfig);
    }
    accessToken = credentials.accessToken;
    refreshToken = credentials.refreshToken;
  }
  final poster = RefreshingPoster(
    endpoint: endpoint,
    accessToken: accessToken,
    refreshToken: refreshToken,
    credentialsPath: credentialsPath,
    postWithToken: (String token, String body) =>
        postTo(endpoint, token, body),
    postRefresh: (Uri url, String body) => postTo(url, null, body),
  );

  await runBridge(
    lines: lines,
    writeLine: (String line) => stdout.writeln(line),
    post: poster.post,
  );
  await stdout.flush();
  // HttpClient.close is synchronous (returns void), not a Future.
  client.close(force: true);
}
