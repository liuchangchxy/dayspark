import 'dart:convert';
import 'dart:typed_data';

import 'package:aws_common/aws_common.dart';
import 'package:aws_signature_v4/aws_signature_v4.dart';
import 'package:dio/dio.dart';

import 'cloud_s3_config.dart';
import 'cloud_state_cipher.dart';
import 'cloud_sync_backend.dart';

/// Result of [S3Backend.testConnection].
class S3ProbeResult {
  const S3ProbeResult({
    required this.documentExists,
    required this.documentEncrypted,
    this.etag,
  });

  final bool documentExists;
  final bool documentEncrypted;
  final String? etag;
}

/// S3-compatible object storage transport signed with AWS Signature V4
/// (`aws_signature_v4` + `dio`).
///
/// Conditional writes always send `If-Match` / `If-None-Match: *` so compliant
/// servers (AWS S3, Cloudflare R2, MinIO, moto 5.x, Ceph) enforce atomic CAS
/// and reject lost races with 412 / 409. Because some S3-compatible gateways
/// silently ignore conditional headers, [verifyEtagBeforeWrite] (default true)
/// also performs a pre-write `HEAD` ETag check and fails fast with
/// [CloudPreconditionFailed] when the remote object moved. That fallback
/// narrows the race window on non-compliant servers but cannot replace atomic
/// server-side preconditions.
class S3Backend implements CloudSyncBackend {
  S3Backend({
    required this.config,
    Dio? client,
    bool verifyEtagBeforeWrite = true,
  }) : _verifyEtagBeforeWrite = verifyEtagBeforeWrite,
       _signer = AWSSigV4Signer(
         credentialsProvider: AWSCredentialsProvider(
           AWSCredentials(config.accessKey.trim(), config.secretKey),
         ),
       ),
       _scope = AWSCredentialScope(
         region: config.region.trim().isEmpty
             ? CloudS3Config.defaultRegion
             : config.region.trim(),
         service: AWSService.s3,
       ),
       _s3Config = S3ServiceConfiguration(signPayload: true),
       _client =
           client ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 20),
               receiveTimeout: const Duration(seconds: 60),
               sendTimeout: const Duration(seconds: 60),
               followRedirects: false,
             ),
           );

  final CloudS3Config config;
  final bool _verifyEtagBeforeWrite;
  final AWSSigV4Signer _signer;
  final AWSCredentialScope _scope;
  final S3ServiceConfiguration _s3Config;
  final Dio _client;

  Uri get _bucketUri {
    final base = Uri.parse(config.normalizedEndpoint);
    final bucket = config.bucket.trim();
    final baseSegments = base.pathSegments.where((s) => s.isNotEmpty);
    if (config.forcePathStyle) {
      return base.replace(
        pathSegments: [...baseSegments, bucket],
        query: null,
        fragment: null,
      );
    }
    return base.replace(
      host: '$bucket.${base.host}',
      pathSegments: [...baseSegments],
      query: null,
      fragment: null,
    );
  }

  Uri get _objectUri => config.documentUri;

  @override
  String get displayTarget => _objectUri.toString();

  @override
  Future<void> ensureReady() async {
    final response = await _send<void>(
      method: AWSHttpMethod.head,
      uri: _bucketUri,
    );
    final status = response.statusCode ?? 0;
    if (status >= 200 && status < 300) return;
    if (status == 404) {
      throw CloudBackendException(
        'S3 bucket "${config.bucket}" not found',
        statusCode: status,
      );
    }
    if (status == 401 || status == 403) {
      throw CloudBackendException(
        'S3 access denied for bucket "${config.bucket}"',
        statusCode: status,
      );
    }
    throw CloudBackendException(
      'S3 HEAD bucket "${config.bucket}" failed',
      statusCode: status,
    );
  }

  @override
  Future<List<CloudFileEntry>> list() async {
    final prefix = config.parentPrefix;
    final uri = _bucketUri.replace(
      queryParameters: {
        'list-type': '2',
        'delimiter': '/',
        if (prefix.isNotEmpty) 'prefix': prefix,
      },
    );
    final response = await _send<String>(
      method: AWSHttpMethod.get,
      uri: uri,
      responseType: ResponseType.plain,
    );
    final status = response.statusCode ?? 0;
    if (status == 404) return const [];
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'S3 ListObjectsV2 failed for "${config.bucket}"',
        statusCode: status,
      );
    }
    return _parseListObjectsV2(response.data ?? '');
  }

  @override
  Future<CloudFileSnapshot?> read() async {
    final response = await _send<String>(
      method: AWSHttpMethod.get,
      uri: _objectUri,
      responseType: ResponseType.plain,
    );
    final status = response.statusCode ?? 0;
    final body = response.data ?? '';
    if (status == 404) {
      if (_isNoSuchBucketError(body)) {
        throw CloudBackendException(
          'S3 bucket "${config.bucket}" not found',
          statusCode: status,
        );
      }
      return null;
    }
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'S3 GET ${config.objectKey} failed',
        statusCode: status,
      );
    }
    final etag = _etagOf(response.headers);
    if (etag == null) {
      // Without a validator the next write could only overwrite blindly.
      throw const CloudBackendException(
        'server returned no ETag; S3 sync needs conditional writes',
      );
    }
    return CloudFileSnapshot(body: body, etag: etag);
  }

  @override
  Future<String> write({
    required String body,
    required String? ifMatch,
  }) async {
    if (_verifyEtagBeforeWrite) {
      await _verifyRemoteEtag(expected: ifMatch);
    }
    final bytes = Uint8List.fromList(utf8.encode(body));
    final headers = <String, String>{
      'content-type': 'application/json; charset=utf-8',
      'content-length': '${bytes.length}',
      if (ifMatch != null) 'if-match': ifMatch else 'if-none-match': '*',
    };
    final response = await _send<String>(
      method: AWSHttpMethod.put,
      uri: _objectUri,
      headers: headers,
      body: bytes,
      responseType: ResponseType.plain,
    );
    final status = response.statusCode ?? 0;
    if (status == 412 || status == 409) {
      throw const CloudPreconditionFailed();
    }
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'S3 PUT ${config.objectKey} failed',
        statusCode: status,
      );
    }
    final fromResponse = _etagOf(response.headers);
    if (fromResponse != null) return fromResponse;
    final fromHead = await _headEtag();
    if (fromHead != null) return fromHead;
    throw CloudBackendException(
      'S3 PUT succeeded but no ETag is exposed; cannot sync safely',
      statusCode: status,
    );
  }

  @override
  Future<void> delete({String? ifMatch}) async {
    if (ifMatch != null && _verifyEtagBeforeWrite) {
      final current = await _headEtag(allowMissing: true);
      if (current == null) return;
      if (!_etagsEqual(current, ifMatch)) {
        throw const CloudPreconditionFailed();
      }
    }
    final headers = <String, String>{
      if (ifMatch != null) 'if-match': ifMatch,
    };
    final response = await _send<void>(
      method: AWSHttpMethod.delete,
      uri: _objectUri,
      headers: headers,
    );
    final status = response.statusCode ?? 0;
    if (status == 412 || status == 409) {
      throw const CloudPreconditionFailed();
    }
    if (status == 404 || status == 200 || status == 204) return;
    if (status >= 200 && status < 300) return;
    throw CloudBackendException(
      'S3 DELETE ${config.objectKey} failed',
      statusCode: status,
    );
  }

  /// Checks bucket reachability and whether the sync document exists (and
  /// whether it is encrypted). Does not modify remote objects.
  Future<S3ProbeResult> testConnection() async {
    await ensureReady();
    final snapshot = await read();
    if (snapshot == null) {
      return const S3ProbeResult(
        documentExists: false,
        documentEncrypted: false,
      );
    }
    return S3ProbeResult(
      documentExists: true,
      documentEncrypted: CloudStateCipher.isEncryptedDocument(snapshot.body),
      etag: snapshot.etag,
    );
  }

  Future<void> _verifyRemoteEtag({required String? expected}) async {
    final current = await _headEtag(allowMissing: true);
    if (expected == null) {
      if (current != null) {
        throw const CloudPreconditionFailed();
      }
      return;
    }
    if (current == null || !_etagsEqual(current, expected)) {
      throw const CloudPreconditionFailed();
    }
  }

  Future<String?> _headEtag({bool allowMissing = false}) async {
    final response = await _send<void>(
      method: AWSHttpMethod.head,
      uri: _objectUri,
    );
    final status = response.statusCode ?? 0;
    if (status == 404 && allowMissing) return null;
    if (status < 200 || status >= 300) {
      throw CloudBackendException(
        'S3 HEAD ${config.objectKey} failed',
        statusCode: status,
      );
    }
    return _etagOf(response.headers);
  }

  Future<Response<T>> _send<T>({
    required AWSHttpMethod method,
    required Uri uri,
    Map<String, String> headers = const {},
    Uint8List? body,
    ResponseType responseType = ResponseType.bytes,
  }) async {
    final awsRequest = AWSHttpRequest.raw(
      method: method,
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      queryParameters: uri.queryParameters.isEmpty ? null : uri.queryParameters,
      headers: headers,
      body: body,
    );
    final signed = _signer.signSync(
      awsRequest,
      credentialScope: _scope,
      serviceConfiguration: _s3Config,
    );
    // Let Dio / dart:io populate the Host header from the request URI so it
    // never duplicates the signed host entry; all other signed headers
    // (Authorization, X-Amz-Date, X-Amz-Content-Sha256, etc.) pass through.
    final wireHeaders = <String, String>{
      for (final entry in signed.headers.entries)
        if (entry.key.toLowerCase() != 'host') entry.key: entry.value,
    };
    return _client.requestUri<T>(
      signed.uri,
      data: body,
      options: Options(
        method: method.value,
        headers: wireHeaders,
        contentType: headers['content-type'],
        responseType: responseType,
        validateStatus: (_) => true,
        followRedirects: false,
      ),
    );
  }

  List<CloudFileEntry> _parseListObjectsV2(String xml) {
    final contentsPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?Contents\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?Contents>',
    );
    final commonPrefixPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?CommonPrefixes\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?CommonPrefixes>',
    );
    final keyPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?Key\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?Key>',
    );
    final prefixPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?Prefix\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?Prefix>',
    );
    final etagPattern = RegExp(
      r'<(?:[A-Za-z0-9_-]+:)?ETag\b[^>]*>([\s\S]*?)</(?:[A-Za-z0-9_-]+:)?ETag>',
    );

    final entries = <CloudFileEntry>[];
    for (final match in commonPrefixPattern.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final prefixMatch = prefixPattern.firstMatch(block);
      if (prefixMatch == null) continue;
      final prefix = _unescapeXml((prefixMatch.group(1) ?? '').trim());
      if (prefix.isEmpty) continue;
      entries.add(CloudFileEntry(path: prefix, isDirectory: true));
    }
    for (final match in contentsPattern.allMatches(xml)) {
      final block = match.group(1) ?? '';
      final keyMatch = keyPattern.firstMatch(block);
      if (keyMatch == null) continue;
      final key = _unescapeXml((keyMatch.group(1) ?? '').trim());
      if (key.isEmpty) continue;
      final etagMatch = etagPattern.firstMatch(block);
      final etagRaw = etagMatch == null
          ? null
          : _unescapeXml((etagMatch.group(1) ?? '').trim());
      entries.add(
        CloudFileEntry(
          path: key,
          etag: (etagRaw == null || etagRaw.isEmpty) ? null : etagRaw,
          isDirectory: key.endsWith('/'),
        ),
      );
    }
    return entries;
  }

  bool _isNoSuchBucketError(String body) =>
      body.contains('<Code>NoSuchBucket</Code>');

  bool _etagsEqual(String a, String b) {
    final ta = a.trim();
    final tb = b.trim();
    if (ta == tb) return true;
    return _stripQuotes(ta) == _stripQuotes(tb);
  }

  String _stripQuotes(String value) {
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      return value.substring(1, value.length - 1);
    }
    return value;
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
}
