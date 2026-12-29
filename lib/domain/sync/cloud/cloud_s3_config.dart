import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// S3-compatible object storage destination and optional E2E encryption secret.
///
/// Access keys, secret keys and encryption passphrases stay in platform secure
/// storage and are never persisted to SharedPreferences, business tables, or
/// logs.
class CloudS3Config {
  const CloudS3Config({
    required this.endpoint,
    this.region = defaultRegion,
    required this.bucket,
    required this.accessKey,
    required this.secretKey,
    this.pathPrefix = '',
    this.passphrase,
    this.forcePathStyle = true,
  });

  static const String defaultRegion = 'us-east-1';
  static const String defaultDocumentKey = 'dayspark/state.json';

  final String endpoint;
  final String region;
  final String bucket;
  final String accessKey;
  final String secretKey;

  /// Optional key prefix prepended to [defaultDocumentKey], e.g. `apps/notes`
  /// produces `apps/notes/dayspark/state.json`.
  final String pathPrefix;

  /// Optional user-held sync passphrase (PBKDF2-HMAC-SHA256) or raw 32-byte
  /// key (`base64:...` / `hex:...`) for end-to-end AES-256-GCM encryption.
  final String? passphrase;

  /// Path-style (`https://endpoint/bucket/key`) works out of the box with
  /// MinIO, s3rver, moto and custom S3 gateways. Set false for virtual-hosted
  /// style (`https://bucket.endpoint/key`).
  final bool forcePathStyle;

  bool get isEncrypted => passphrase != null && passphrase!.isNotEmpty;

  String get normalizedEndpoint =>
      endpoint.trim().replaceAll(RegExp(r'/+$'), '');

  String get normalizedPrefix =>
      pathPrefix.trim().replaceAll(RegExp(r'^/+|/+$'), '');

  /// Full S3 object key for the sync snapshot document.
  String get objectKey {
    final prefix = normalizedPrefix;
    if (prefix.isEmpty) return defaultDocumentKey;
    return '$prefix/$defaultDocumentKey';
  }

  /// Parent prefix used when listing objects around the sync document.
  String get parentPrefix {
    final key = objectKey;
    final index = key.lastIndexOf('/');
    if (index < 0) return '';
    return key.substring(0, index + 1);
  }

  bool get isComplete {
    final uri = Uri.tryParse(normalizedEndpoint);
    final validEndpoint =
        uri != null &&
        uri.host.isNotEmpty &&
        (uri.isScheme('http') || uri.isScheme('https'));
    return validEndpoint &&
        region.trim().isNotEmpty &&
        bucket.trim().isNotEmpty &&
        accessKey.trim().isNotEmpty &&
        secretKey.isNotEmpty;
  }

  /// Where the sync document lives, for settings display and diagnostics.
  Uri get documentUri {
    final base = Uri.parse(normalizedEndpoint);
    final b = bucket.trim();
    final keySegments = objectKey.split('/').where((s) => s.isNotEmpty);
    if (forcePathStyle) {
      final baseSegments = base.pathSegments.where((s) => s.isNotEmpty);
      return base.replace(
        pathSegments: [...baseSegments, b, ...keySegments],
        query: null,
        fragment: null,
      );
    }
    final baseSegments = base.pathSegments.where((s) => s.isNotEmpty);
    return base.replace(
      host: '$b.${base.host}',
      pathSegments: [...baseSegments, ...keySegments],
      query: null,
      fragment: null,
    );
  }

  /// Safe summary for debugging/logging without credentials or passphrase.
  @override
  String toString() =>
      'CloudS3Config(target: $documentUri, region: $region, '
      'hasCredentials: ${accessKey.isNotEmpty && secretKey.isNotEmpty}, '
      'encrypted: $isEncrypted, pathStyle: $forcePathStyle)';
}

abstract class CloudS3ConfigStore {
  Future<CloudS3Config?> load();
  Future<void> save(CloudS3Config config);
  Future<void> clear();
}

class PrefsCloudS3ConfigStore implements CloudS3ConfigStore {
  PrefsCloudS3ConfigStore(
    this._prefs, {
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  static const _endpointKey = 'cloud_s3_endpoint';
  static const _regionKey = 'cloud_s3_region';
  static const _bucketKey = 'cloud_s3_bucket';
  static const _pathPrefixKey = 'cloud_s3_path_prefix';
  static const _forcePathStyleKey = 'cloud_s3_force_path_style';
  static const _accessKeyStorageKey = 'cloud_s3_access_key';
  static const _secretKeyStorageKey = 'cloud_s3_secret_key';
  static const _passphraseStorageKey = 'cloud_s3_passphrase';

  final SharedPreferences _prefs;
  final FlutterSecureStorage _storage;

  /// Returns the currently stored destination URI without touching platform
  /// secure storage, so target-change detection can run safely everywhere.
  String? readTargetUri() {
    final endpoint = _prefs.getString(_endpointKey);
    if (endpoint == null || endpoint.isEmpty) return null;
    final bucket = _prefs.getString(_bucketKey) ?? '';
    final pathPrefix = _prefs.getString(_pathPrefixKey) ?? '';
    final forcePathStyle = _prefs.getBool(_forcePathStyleKey) ?? true;
    return CloudS3Config(
      endpoint: endpoint,
      bucket: bucket,
      accessKey: '',
      secretKey: '',
      pathPrefix: pathPrefix,
      forcePathStyle: forcePathStyle,
    ).documentUri.toString();
  }

  @override
  Future<CloudS3Config?> load() async {
    final endpoint = _prefs.getString(_endpointKey);
    if (endpoint == null || endpoint.isEmpty) return null;
    final region = _prefs.getString(_regionKey);
    return CloudS3Config(
      endpoint: endpoint,
      region: (region == null || region.isEmpty)
          ? CloudS3Config.defaultRegion
          : region,
      bucket: _prefs.getString(_bucketKey) ?? '',
      pathPrefix: _prefs.getString(_pathPrefixKey) ?? '',
      forcePathStyle: _prefs.getBool(_forcePathStyleKey) ?? true,
      accessKey: await _storage.read(key: _accessKeyStorageKey) ?? '',
      secretKey: await _storage.read(key: _secretKeyStorageKey) ?? '',
      passphrase: await _storage.read(key: _passphraseStorageKey),
    );
  }

  @override
  Future<void> save(CloudS3Config config) async {
    await _prefs.setString(_endpointKey, config.normalizedEndpoint);
    final region = config.region.trim();
    await _prefs.setString(
      _regionKey,
      region.isEmpty ? CloudS3Config.defaultRegion : region,
    );
    await _prefs.setString(_bucketKey, config.bucket.trim());
    final prefix = config.normalizedPrefix;
    if (prefix.isEmpty) {
      await _prefs.remove(_pathPrefixKey);
    } else {
      await _prefs.setString(_pathPrefixKey, prefix);
    }
    await _prefs.setBool(_forcePathStyleKey, config.forcePathStyle);

    final accessKey = config.accessKey.trim();
    if (accessKey.isEmpty) {
      await _storage.delete(key: _accessKeyStorageKey);
    } else {
      await _storage.write(key: _accessKeyStorageKey, value: accessKey);
    }
    if (config.secretKey.isEmpty) {
      await _storage.delete(key: _secretKeyStorageKey);
    } else {
      await _storage.write(key: _secretKeyStorageKey, value: config.secretKey);
    }
    final passphrase = config.passphrase;
    if (passphrase == null || passphrase.isEmpty) {
      await _storage.delete(key: _passphraseStorageKey);
    } else {
      await _storage.write(key: _passphraseStorageKey, value: passphrase);
    }
  }

  @override
  Future<void> clear() async {
    await _prefs.remove(_endpointKey);
    await _prefs.remove(_regionKey);
    await _prefs.remove(_bucketKey);
    await _prefs.remove(_pathPrefixKey);
    await _prefs.remove(_forcePathStyleKey);
    await _storage.delete(key: _accessKeyStorageKey);
    await _storage.delete(key: _secretKeyStorageKey);
    await _storage.delete(key: _passphraseStorageKey);
  }
}
