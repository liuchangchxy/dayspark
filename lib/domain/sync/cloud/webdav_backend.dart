import 'dart:convert';

import 'package:dio/dio.dart';

import 'cloud_state_cipher.dart';
import 'cloud_sync_backend.dart';
import 'cloud_webdav_config.dart';

/// Result of [WebDavBackend.testConnection].
class WebDavProbeResult {
  const WebDavProbeResult({
    required this.documentExists,
    required this.documentEncrypted,
    this.etag,
  });

  final bool documentExists;
  final bool documentEncrypted;
  final String? etag;
}

/// WebDAV transport (RFC 4918): `PROPFIND` list, `GET` read, conditional `PUT`
/// write (`If-Match` / `If-None-Match` + `ETag`), `DELETE`, and `MKCOL`
/// directory creation. Refuses blind overwrites when the server omits ETags.
class WebDavBackend implements CloudSyncBackend {
  WebDavBackend({
    required String baseUrl,
    required String documentPath,
    String? username,
    String? password,
    Map<String, String> extraHeaders = const {},
    Dio? client,
    Future<void> Function(Duration duration)? delay,
  }) : _baseUrl = normalizeWebDavBaseUrl(baseUrl),
       _documentPath = normalizeWebDavDocumentPath(documentPath),
       _extraHeaders = Map<String, String>.from(extraHeaders),
       _client =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(seconds: 60),
               sendTimeout: const Duration(seconds: 60),
               followRedirects: false,
             ),
           ),
       _delay = delay ?? Future<void>.delayed {
    if (username != null && username.isNotEmpty) {
      final token = base64Encode(utf8.encode('$username:${password ?? ''}'));
      _extraHeaders['Authorization'] = 'Basic $token';
    }
  }

  /// Apache `mod_dav` (`FileETag MTime Size`) returns weak validators (`W/"..."`)
  /// during the 1-second mtime window after a write. Waiting slightly past
  /// 1 second allows the server to promote the validator to a strong ETag so
  /// RFC 9110 `If-Match` strong comparison succeeds without blind overwrites.
  static const Duration weakEtagWaitDuration = Duration(milliseconds: 1200);

  final String _baseUrl;
  final String _documentPath;
  final Map<String, String> _extraHeaders;
  final Dio _client;
  final Future<void> Function(Duration duration) _delay;

  String get _documentUrl => '$_baseUrl$_documentPath';

  String get _parentPath {
    final index = _documentPath.lastIndexOf('/');
    if (index <= 0) return '/';
    return _documentPath.substring(0, index + 1);
  }

  String get _parentUrl => '$_baseUrl$_parentPath';

  @override
  String get displayTarget => _documentUrl;

  @override
  Future<void> ensureReady() async {
    final segments = _parentPath
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return;

    var current = '';
    for (final segment in segments) {
      current = '$current/$segment';
      final url = '$_baseUrl$current/';
      final response = await _client.request<void>(
        url,
        options: Options(
          method: 'MKCOL',
          headers: _extraHeaders,
          validateStatus: (_) => true,
          followRedirects: false,
        ),
      );
      final status = response.statusCode ?? 0;
      // 201 created; 405 already exists (RFC 4918 §9.3.1); 301/200 accepted
      // by servers that already have the collection or redirect to slash form.
      if (status == 201 || status == 200 || status == 405 || status == 301) {
        continue;
      }
      if (status >= 200 && status < 300) continue;
      throw CloudBackendException(
        'MKCOL failed for $url',
        statusCode: status,
      );
    }
  }

  @override
  Future<List<CloudFileEntry>> list() async {
    const body =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<d:propfind xmlns:d="DAV:">'
        '<d:prop><d:resourcetype/><d:getetag/></d:prop>'
        '</d:propfind>';
    final response = await _client.request<String>(
      _parentUrl,
      data: body,
      options: Options(
        method: 'PROPFIND',
        headers: {
          ..._extraHeaders,
          'Depth': '1',
          'Content-Type': 'application/xml; charset=utf-8',
        },
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 404) return const [];
    if (status != 207 && (status < 200 || status >= 300)) {
      throw CloudBackendException(
        'PROPFIND $_parentUrl failed',
        statusCode: status,
      );
    }
    return _parsePropfind(response.data ?? '');
  }

  @override
  Future<CloudFileSnapshot?> read() async {
    final response = await _client.get<String>(
      _documentUrl,
      options: Options(
        responseType: ResponseType.plain,
        headers: _extraHeaders,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 404 || status == 410) return null;
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'GET $_documentUrl failed',
        statusCode: status,
      );
    }
    final etag = _etagOf(response.headers);
    if (etag == null) {
      // Without a validator the next write could only overwrite blindly.
      throw const CloudBackendException(
        'server returned no ETag; WebDAV sync needs conditional writes',
      );
    }
    return CloudFileSnapshot(body: response.data ?? '', etag: etag);
  }

  @override
  Future<String> write({
    required String body,
    required String? ifMatch,
  }) async {
    final effectiveIfMatch = ifMatch == null
        ? null
        : await _resolveIfMatch(ifMatch);
    final headers = <String, String>{
      ..._extraHeaders,
      'Content-Type': 'application/json; charset=utf-8',
      if (effectiveIfMatch != null)
        'If-Match': effectiveIfMatch
      else
        'If-None-Match': '*',
    };
    final response = await _client.put<String>(
      _documentUrl,
      data: body,
      options: Options(
        headers: headers,
        contentType: 'application/json; charset=utf-8',
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 412) throw const CloudPreconditionFailed();
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'PUT $_documentUrl failed',
        statusCode: status,
      );
    }
    final fromResponse = _etagOf(response.headers);
    if (fromResponse != null) return fromResponse;
    // Many servers only hand the validator out on a subsequent HEAD.
    final head = await _client.head<void>(
      _documentUrl,
      options: Options(
        headers: _extraHeaders,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final fromHead = _etagOf(head.headers);
    if (fromHead != null) return fromHead;
    throw CloudBackendException(
      'PUT succeeded but no ETag is exposed; cannot sync safely',
      statusCode: status,
    );
  }

  @override
  Future<void> delete({String? ifMatch}) async {
    final effectiveIfMatch = ifMatch == null
        ? null
        : await _resolveIfMatch(ifMatch);
    final headers = <String, String>{
      ..._extraHeaders,
      if (effectiveIfMatch != null) 'If-Match': effectiveIfMatch,
    };
    final response = await _client.delete<void>(
      _documentUrl,
      options: Options(
        headers: headers,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 412) throw const CloudPreconditionFailed();
    if (status == 404 || status == 410 || status == 200 || status == 204) {
      return;
    }
    if (status >= 200 && status < 300) return;
    throw CloudBackendException(
      'DELETE $_documentUrl failed',
      statusCode: status,
    );
  }

  /// Ensures the target directory exists and checks whether the document is
  /// reachable (and exposes an ETag if present). Does not modify remote data.
  Future<WebDavProbeResult> testConnection() async {
    await ensureReady();
    final snapshot = await read();
    if (snapshot == null) {
      return const WebDavProbeResult(
        documentExists: false,
        documentEncrypted: false,
      );
    }
    return WebDavProbeResult(
      documentExists: true,
      documentEncrypted: CloudStateCipher.isEncryptedDocument(snapshot.body),
      etag: snapshot.etag,
    );
  }

  List<CloudFileEntry> _parsePropfind(String xml) {
    final responsePattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?response\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?response>',
      caseSensitive: false,
    );
    final hrefPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?href\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?href>',
      caseSensitive: false,
    );
    final etagPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?getetag\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?getetag>',
      caseSensitive: false,
    );
    final collectionPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?collection\b[^>]*/>',
      caseSensitive: false,
    );

    final entries = <CloudFileEntry>[];
    for (final match in responsePattern.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final hrefMatch = hrefPattern.firstMatch(block);
      if (hrefMatch == null) continue;
      final rawHref = _unescapeXml((hrefMatch.group(1) ?? '').trim());
      if (rawHref.isEmpty) continue;
      final parsedUri = Uri.tryParse(rawHref);
      final path = parsedUri == null ? rawHref : parsedUri.path;
      final etagMatch = etagPattern.firstMatch(block);
      final etagRaw = etagMatch == null
          ? null
          : _unescapeXml((etagMatch.group(1) ?? '').trim());
      final isDir = collectionPattern.hasMatch(block) || path.endsWith('/');
      entries.add(
        CloudFileEntry(
          path: path,
          etag: (etagRaw == null || etagRaw.isEmpty) ? null : etagRaw,
          isDirectory: isDir,
        ),
      );
    }
    return entries;
  }

  String _unescapeXml(String input) => input
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  String? _etagOf(Headers headers) {
    final raw = headers.value('etag');
    if (raw == null || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  /// Resolves a conditional `If-Match` validator under RFC 9110 strong
  /// comparison rules. Strong ETags pass through with zero delay. Weak ETags
  /// wait briefly past Apache `mod_dav`'s 1-second mtime window, re-check via
  /// `HEAD`, and only proceed if promoted to a strong ETag with the exact same
  /// opaque tag value.
  Future<String> _resolveIfMatch(String ifMatch) async {
    final trimmed = ifMatch.trim();
    if (!_isWeakEtag(trimmed)) return ifMatch;

    await _delay(weakEtagWaitDuration);
    final head = await _client.head<void>(
      _documentUrl,
      options: Options(
        headers: _extraHeaders,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
    final headStatus = head.statusCode ?? 0;
    if (headStatus == 404 || headStatus == 410) {
      throw const CloudPreconditionFailed();
    }
    if (headStatus < 200 || headStatus >= 300) {
      throw CloudBackendException(
        'HEAD $_documentUrl failed',
        statusCode: headStatus,
      );
    }
    final latest = _etagOf(head.headers);
    if (latest == null) {
      throw CloudBackendException(
        'HEAD succeeded but no ETag is exposed; cannot sync safely',
        statusCode: headStatus,
      );
    }
    if (_strongEtagValue(latest) != _strongEtagValue(trimmed)) {
      throw const CloudPreconditionFailed();
    }
    if (_isWeakEtag(latest)) {
      throw const CloudBackendException(
        'server still returned a weak ETag after waiting; '
        'conditional requests require a strong ETag',
      );
    }
    return latest;
  }

  static bool _isWeakEtag(String etag) =>
      etag.startsWith('W/') || etag.startsWith('w/');

  static String _strongEtagValue(String etag) =>
      _isWeakEtag(etag) ? etag.substring(2) : etag;
}
