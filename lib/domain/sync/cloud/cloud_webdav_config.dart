import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Validates and normalizes a WebDAV base URL.
///
/// Rejects empty values, non-http(s) schemes, query (`?`) or fragment (`#`)
/// delimiters, backslashes, and `..` path traversal segments.
String normalizeWebDavBaseUrl(String rawBaseUrl) {
  final trimmed = rawBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (trimmed.isEmpty) {
    throw const FormatException('WebDAV base URL must not be empty.');
  }
  if (trimmed.contains('?') || trimmed.contains('#')) {
    throw const FormatException(
      'WebDAV base URL must not contain "?" or "#".',
    );
  }
  if (trimmed.contains('\\')) {
    throw const FormatException(
      'WebDAV base URL must not contain backslashes.',
    );
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.host.isEmpty ||
      (!uri.isScheme('http') && !uri.isScheme('https'))) {
    throw const FormatException(
      'WebDAV base URL must be an absolute http or https URL.',
    );
  }
  // Inspect the raw path before Uri normalizes dot segments like "/dav/../other".
  final schemeEnd = trimmed.indexOf('://');
  final pathStart = trimmed.indexOf('/', schemeEnd + 3);
  if (pathStart >= 0) {
    final rawPath = trimmed.substring(pathStart);
    for (final segment in rawPath.split('/')) {
      if (segment.isEmpty) continue;
      _validateWebDavPathSegment(segment, label: 'base URL');
    }
  }
  return trimmed;
}

/// Validates and normalizes a WebDAV document path.
///
/// Rejects empty paths, query (`?`) or fragment (`#`) delimiters, backslashes,
/// invalid percent-encoding, and `..` traversal segments (raw or encoded).
String normalizeWebDavDocumentPath(String rawPath) {
  final trimmed = rawPath.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('WebDAV document path must not be empty.');
  }
  if (trimmed.contains('?') || trimmed.contains('#')) {
    throw const FormatException(
      'WebDAV document path must not contain "?" or "#".',
    );
  }
  if (trimmed.contains('\\')) {
    throw const FormatException(
      'WebDAV document path must not contain backslashes.',
    );
  }
  final normalized = trimmed.startsWith('/') ? trimmed : '/$trimmed';
  for (final segment in normalized.split('/')) {
    if (segment.isEmpty) continue;
    _validateWebDavPathSegment(segment, label: 'document path');
  }
  return normalized;
}

void _validateWebDavPathSegment(String segment, {required String label}) {
  final String decoded;
  try {
    decoded = Uri.decodeComponent(segment);
  } on ArgumentError {
    throw FormatException(
      'WebDAV $label contains invalid percent-encoding.',
    );
  }
  if (segment == '..' || decoded == '..') {
    throw FormatException(
      'WebDAV $label must not contain ".." traversal segments.',
    );
  }
  if (decoded.contains('?') ||
      decoded.contains('#') ||
      decoded.contains('/') ||
      decoded.contains('\\')) {
    throw FormatException(
      'WebDAV $label contains disallowed characters.',
    );
  }
}

/// WebDAV destination and optional E2E encryption secret.
///
/// Passwords and encryption passphrases stay in platform secure storage and
/// are never persisted to SharedPreferences, business tables, or logs.
class CloudWebDavConfig {
  const CloudWebDavConfig({
    required this.baseUrl,
    this.documentPath = defaultDocumentPath,
    this.username,
    this.password,
    this.passphrase,
  });

  static const String defaultDocumentPath = '/dayspark/state.json';

  final String baseUrl;
  final String documentPath;
  final String? username;
  final String? password;

  /// Optional user-held sync passphrase (PBKDF2-HMAC-SHA256) or raw 32-byte
  /// key (`base64:...` / `hex:...`) for end-to-end AES-256-GCM encryption.
  final String? passphrase;

  bool get isComplete {
    if (baseUrl.trim().isEmpty || documentPath.trim().isEmpty) return false;
    try {
      normalizeWebDavBaseUrl(baseUrl);
      normalizeWebDavDocumentPath(documentPath);
      return true;
    } on FormatException {
      return false;
    }
  }

  bool get isEncrypted => passphrase != null && passphrase!.isNotEmpty;

  /// Where a person would look for the document, for settings display.
  Uri get documentUri {
    final base = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final path = documentPath.startsWith('/')
        ? documentPath
        : '/$documentPath';
    return Uri.parse('$base$path');
  }

  /// Safe summary for debugging/logging without credentials or passphrase.
  @override
  String toString() =>
      'CloudWebDavConfig(target: $documentUri, hasAuth: ${username?.isNotEmpty ?? false}, encrypted: $isEncrypted)';
}

abstract class CloudWebDavConfigStore {
  Future<CloudWebDavConfig?> load();
  Future<void> save(CloudWebDavConfig config);
  Future<void> clear();
}

class PrefsCloudWebDavConfigStore implements CloudWebDavConfigStore {
  PrefsCloudWebDavConfigStore(
    this._prefs, {
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const _baseUrlKey = 'cloud_webdav_base_url';
  static const _documentPathKey = 'cloud_webdav_document_path';
  static const _usernameKey = 'cloud_webdav_username';
  static const _passwordKey = 'cloud_webdav_password';
  static const _passphraseKey = 'cloud_webdav_passphrase';

  final SharedPreferences _prefs;
  final FlutterSecureStorage _storage;

  /// Returns the currently stored destination URI without touching platform
  /// secure storage, so target-change detection can run safely everywhere.
  String? readTargetUri() {
    final baseUrl = _prefs.getString(_baseUrlKey);
    if (baseUrl == null || baseUrl.isEmpty) return null;
    final path =
        _prefs.getString(_documentPathKey) ??
        CloudWebDavConfig.defaultDocumentPath;
    return CloudWebDavConfig(baseUrl: baseUrl, documentPath: path)
        .documentUri
        .toString();
  }

  @override
  Future<CloudWebDavConfig?> load() async {
    final baseUrl = _prefs.getString(_baseUrlKey);
    if (baseUrl == null || baseUrl.isEmpty) return null;
    return CloudWebDavConfig(
      baseUrl: baseUrl,
      documentPath:
          _prefs.getString(_documentPathKey) ??
          CloudWebDavConfig.defaultDocumentPath,
      username: _prefs.getString(_usernameKey),
      password: await _storage.read(key: _passwordKey),
      passphrase: await _storage.read(key: _passphraseKey),
    );
  }

  @override
  Future<void> save(CloudWebDavConfig config) async {
    final normalizedBaseUrl = normalizeWebDavBaseUrl(config.baseUrl);
    final rawPath = config.documentPath.trim().isEmpty
        ? CloudWebDavConfig.defaultDocumentPath
        : config.documentPath;
    final normalizedPath = normalizeWebDavDocumentPath(rawPath);
    await _prefs.setString(_baseUrlKey, normalizedBaseUrl);
    await _prefs.setString(_documentPathKey, normalizedPath);
    final username = config.username?.trim();
    if (username == null || username.isEmpty) {
      await _prefs.remove(_usernameKey);
      await _storage.delete(key: _passwordKey);
    } else {
      await _prefs.setString(_usernameKey, username);
      final password = config.password;
      if (password == null || password.isEmpty) {
        await _storage.delete(key: _passwordKey);
      } else {
        await _storage.write(key: _passwordKey, value: password);
      }
    }
    final passphrase = config.passphrase;
    if (passphrase == null || passphrase.isEmpty) {
      await _storage.delete(key: _passphraseKey);
    } else {
      await _storage.write(key: _passphraseKey, value: passphrase);
    }
  }

  @override
  Future<void> clear() async {
    await _prefs.remove(_baseUrlKey);
    await _prefs.remove(_documentPathKey);
    await _prefs.remove(_usernameKey);
    await _storage.delete(key: _passwordKey);
    await _storage.delete(key: _passphraseKey);
  }
}
