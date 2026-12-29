import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  bool get isComplete =>
      baseUrl.trim().isNotEmpty && documentPath.trim().isNotEmpty;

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
    await _prefs.setString(_baseUrlKey, config.baseUrl.trim());
    await _prefs.setString(
      _documentPathKey,
      config.documentPath.trim().isEmpty
          ? CloudWebDavConfig.defaultDocumentPath
          : config.documentPath.trim(),
    );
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
