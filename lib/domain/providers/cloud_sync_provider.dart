import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_s3_config.dart';
import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_backend.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_engine.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
import 'package:dayspark/domain/sync/cloud/s3_backend.dart';
import 'package:dayspark/domain/sync/cloud/webdav_backend.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:dayspark/domain/sync/sync_engine.dart' show SyncStatus;
import 'package:dayspark/domain/sync/sync_outbox.dart';

/// Builds the cloud backend for a WebDAV configuration — the test seam that
/// replaces Dio with a fake without touching the network.
final cloudSyncBackendFactoryProvider =
    Provider<CloudSyncBackend Function(CloudWebDavConfig config)>((ref) {
      return (config) => WebDavBackend(
        baseUrl: config.baseUrl,
        documentPath: config.documentPath,
        username: config.username,
        password: config.password,
      );
    });

/// Builds the cloud backend for an S3-compatible configuration — the test seam
/// that replaces Dio with a fake without touching the network.
final cloudS3BackendFactoryProvider =
    Provider<CloudSyncBackend Function(CloudS3Config config)>((ref) {
      return (config) => S3Backend(config: config);
    });

/// Builds the optional E2E cipher from the saved WebDAV passphrase/key.
final cloudSyncCipherFactoryProvider =
    Provider<CloudStateCipher? Function(CloudWebDavConfig config)>((ref) {
      return (config) {
        final secret = config.passphrase;
        if (secret == null || secret.isEmpty) return null;
        return CloudStateCipher.fromUserSecret(secret);
      };
    });

/// Builds the optional E2E cipher from the saved S3 passphrase/key.
final cloudS3CipherFactoryProvider =
    Provider<CloudStateCipher? Function(CloudS3Config config)>((ref) {
      return (config) {
        final secret = config.passphrase;
        if (secret == null || secret.isEmpty) return null;
        return CloudStateCipher.fromUserSecret(secret);
      };
    });

final cloudWebDavConfigProvider = FutureProvider<CloudWebDavConfig?>((
  ref,
) async {
  final settings = await ref.watch(syncSettingsProvider.future);
  return PrefsCloudWebDavConfigStore(settings.prefs).load();
});

final cloudS3ConfigProvider = FutureProvider<CloudS3Config?>((ref) async {
  final settings = await ref.watch(syncSettingsProvider.future);
  return PrefsCloudS3ConfigStore(settings.prefs).load();
});

/// The cloud-drive engine for the active source. Null while the self-hosted
/// server is selected, or until the selected drive destination is complete.
final cloudSyncEngineProvider = Provider<CloudSyncEngine?>((ref) {
  final settings = ref.watch(syncSettingsProvider).valueOrNull;
  final source = settings?.source;
  if (settings == null || source == null || !source.isCloudDrive) {
    return null;
  }

  final CloudSyncBackend backend;
  final CloudStateCipher? cipher;
  switch (source) {
    case CloudSyncSource.webdav:
      final config = ref.watch(cloudWebDavConfigProvider).valueOrNull;
      if (config == null || !config.isComplete) return null;
      backend = ref.watch(cloudSyncBackendFactoryProvider)(config);
      cipher = ref.watch(cloudSyncCipherFactoryProvider)(config);
    case CloudSyncSource.s3:
      final config = ref.watch(cloudS3ConfigProvider).valueOrNull;
      if (config == null || !config.isComplete) return null;
      backend = ref.watch(cloudS3BackendFactoryProvider)(config);
      cipher = ref.watch(cloudS3CipherFactoryProvider)(config);
    default:
      return null;
  }

  final engine = CloudSyncEngine(
    db: ref.watch(databaseProvider),
    backend: backend,
    snapshots: PrefsSyncSnapshotStore(settings.prefs),
    stateStore: PrefsCloudSyncStateStore(settings.prefs),
    cipher: cipher,
  );
  unawaited(engine.start());

  var wasOffline = false;
  final connSub = Connectivity().onConnectivityChanged.listen(
    (results) {
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online && wasOffline) unawaited(engine.requestRound());
      wasOffline = !online;
    },
    onError: (Object e) => debugPrint('cloud sync: connectivity error: $e'),
  );
  ref.onDispose(() async {
    await connSub.cancel();
    await engine.stop();
  });
  return engine;
});

class CloudSyncStatusNotifier extends Notifier<SyncStatus> {
  @override
  SyncStatus build() {
    final engine = ref.watch(cloudSyncEngineProvider);
    if (engine == null) return const SyncStatus();
    final sub = engine.statusStream.listen((next) => state = next);
    ref.onDispose(sub.cancel);
    return engine.status;
  }
}

final cloudSyncStatusProvider =
    NotifierProvider<CloudSyncStatusNotifier, SyncStatus>(
      CloudSyncStatusNotifier.new,
    );

/// The one status the top bar, Me and Account read, regardless of which
/// transport is active.
final activeSyncStatusProvider = Provider<SyncStatus>((ref) {
  final settings = ref.watch(syncSettingsProvider).valueOrNull;
  if (settings?.source?.isCloudDrive ?? false) {
    return ref.watch(cloudSyncStatusProvider);
  }
  return ref.watch(syncStatusProvider);
});

/// Whether the active transport is ready to run: a signed-in server session
/// or a complete WebDAV / S3 destination. The R9 sync state uses this instead
/// of "logged in", because a drive has no account.
final syncConfiguredProvider = Provider<bool>((ref) {
  final settings = ref.watch(syncSettingsProvider).valueOrNull;
  if (settings == null) return false;
  return switch (settings.source) {
    CloudSyncSource.webdav =>
      ref.watch(cloudWebDavConfigProvider).valueOrNull?.isComplete ?? false,
    CloudSyncSource.s3 =>
      ref.watch(cloudS3ConfigProvider).valueOrNull?.isComplete ?? false,
    _ => ref.watch(accountAuthProvider).valueOrNull?.email != null,
  };
});

class CloudSyncController {
  CloudSyncController(this._ref);

  final Ref _ref;

  /// Switching sources migrates: cursor, diff-base snapshots and the
  /// document validator are dropped, then every local row is re-queued so
  /// the new destination receives the full dataset. The rows themselves
  /// stay — this is a migration, not a reset.
  Future<void> selectSource(CloudSyncSource next) async {
    final settings = await _ref.read(syncSettingsProvider.future);
    final switched = await CloudSourceSwitch(
      sources: PrefsCloudSyncSourceStore(settings.prefs),
      stateStore: PrefsCloudSyncStateStore(settings.prefs),
      cursorStore: PrefsSyncCursorStore(settings.prefs),
      snapshots: PrefsSyncSnapshotStore(settings.prefs),
    ).switchTo(next);
    if (!switched) return;
    await SyncOutbox.enqueueFullSnapshot(_ref.read(databaseProvider));
    _ref.invalidate(syncSettingsProvider);
    await _ref.read(syncSettingsProvider.future);
    // Both engines are built from the source read above; rebuild them now
    // rather than waiting for an unrelated provider invalidation.
    _ref.invalidate(syncEngineProvider);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  Future<void> saveWebDav(CloudWebDavConfig config) async {
    final settings = await _ref.read(syncSettingsProvider.future);
    final store = PrefsCloudWebDavConfigStore(settings.prefs);
    final previousTarget = store.readTargetUri();
    await store.save(config);
    if (settings.source == CloudSyncSource.webdav &&
        previousTarget != null &&
        previousTarget != config.documentUri.toString()) {
      await PrefsCloudSyncStateStore(settings.prefs).clear();
      await PrefsSyncSnapshotStore(settings.prefs).clear();
    }
    _ref.invalidate(cloudWebDavConfigProvider);
    // Wait for the new config so a "Sync now" that follows can build the
    // engine immediately instead of reading a loading provider as null.
    await _ref.read(cloudWebDavConfigProvider.future);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  /// Clears WebDAV credentials, passphrase, and — when WebDAV is the active
  /// source — sync state and diff-base snapshots, then stops the cloud engine.
  /// Local data is kept intact.
  Future<void> clearWebDav() async {
    final settings = await _ref.read(syncSettingsProvider.future);
    await PrefsCloudWebDavConfigStore(settings.prefs).clear();
    if (settings.source == CloudSyncSource.webdav) {
      await PrefsCloudSyncStateStore(settings.prefs).clear();
      await PrefsSyncSnapshotStore(settings.prefs).clear();
    }
    _ref.invalidate(cloudWebDavConfigProvider);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  Future<WebDavProbeResult> testWebDav(CloudWebDavConfig config) async {
    final backend = _ref.read(cloudSyncBackendFactoryProvider)(config);
    if (backend is WebDavBackend) {
      return backend.testConnection();
    }
    await backend.ensureReady();
    final snap = await backend.read();
    return WebDavProbeResult(
      documentExists: snap != null,
      documentEncrypted:
          snap != null && CloudStateCipher.isEncryptedDocument(snap.body),
      etag: snap?.etag,
    );
  }

  Future<void> saveS3(CloudS3Config config) async {
    final settings = await _ref.read(syncSettingsProvider.future);
    final store = PrefsCloudS3ConfigStore(settings.prefs);
    final previousTarget = store.readTargetUri();
    await store.save(config);
    if (settings.source == CloudSyncSource.s3 &&
        previousTarget != null &&
        previousTarget != config.documentUri.toString()) {
      await PrefsCloudSyncStateStore(settings.prefs).clear();
      await PrefsSyncSnapshotStore(settings.prefs).clear();
    }
    _ref.invalidate(cloudS3ConfigProvider);
    // Wait for the new config so a "Sync now" that follows can build the
    // engine immediately instead of reading a loading provider as null.
    await _ref.read(cloudS3ConfigProvider.future);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  /// Clears S3 credentials, passphrase, and — when S3 is the active source —
  /// sync state and diff-base snapshots, then stops the cloud engine. Local
  /// data is kept intact.
  Future<void> clearS3() async {
    final settings = await _ref.read(syncSettingsProvider.future);
    await PrefsCloudS3ConfigStore(settings.prefs).clear();
    if (settings.source == CloudSyncSource.s3) {
      await PrefsCloudSyncStateStore(settings.prefs).clear();
      await PrefsSyncSnapshotStore(settings.prefs).clear();
    }
    _ref.invalidate(cloudS3ConfigProvider);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  Future<S3ProbeResult> testS3(CloudS3Config config) async {
    final backend = _ref.read(cloudS3BackendFactoryProvider)(config);
    if (backend is S3Backend) {
      return backend.testConnection();
    }
    await backend.ensureReady();
    final snap = await backend.read();
    return S3ProbeResult(
      documentExists: snap != null,
      documentEncrypted:
          snap != null && CloudStateCipher.isEncryptedDocument(snap.body),
      etag: snap?.etag,
    );
  }

  Future<bool> syncNow() async {
    final engine = _ref.read(cloudSyncEngineProvider);
    if (engine == null) return false;
    return engine.syncNow();
  }
}

final cloudSyncControllerProvider = Provider<CloudSyncController>(
  CloudSyncController.new,
);
