import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_state_cipher.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_backend.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_engine.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/cloud/cloud_webdav_config.dart';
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

/// Builds the optional E2E cipher from the saved WebDAV passphrase/key.
final cloudSyncCipherFactoryProvider =
    Provider<CloudStateCipher? Function(CloudWebDavConfig config)>((ref) {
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

/// The cloud-drive engine for the active source. Null while another source
/// is selected, or until a complete WebDAV destination is configured.
final cloudSyncEngineProvider = Provider<CloudSyncEngine?>((ref) {
  final settings = ref.watch(syncSettingsProvider).valueOrNull;
  if (settings == null || settings.source != CloudSyncSource.webdav) {
    return null;
  }
  final config = ref.watch(cloudWebDavConfigProvider).valueOrNull;
  if (config == null || !config.isComplete) return null;

  final engine = CloudSyncEngine(
    db: ref.watch(databaseProvider),
    backend: ref.watch(cloudSyncBackendFactoryProvider)(config),
    snapshots: PrefsSyncSnapshotStore(settings.prefs),
    stateStore: PrefsCloudSyncStateStore(settings.prefs),
    cipher: ref.watch(cloudSyncCipherFactoryProvider)(config),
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
  if (settings?.source == CloudSyncSource.webdav) {
    return ref.watch(cloudSyncStatusProvider);
  }
  return ref.watch(syncStatusProvider);
});

/// Whether the active transport is ready to run: a signed-in server session
/// or a complete WebDAV destination. The R9 sync state uses this instead of
/// "logged in", because a drive has no account.
final syncConfiguredProvider = Provider<bool>((ref) {
  final settings = ref.watch(syncSettingsProvider).valueOrNull;
  if (settings == null) return false;
  if (settings.source == CloudSyncSource.webdav) {
    return ref.watch(cloudWebDavConfigProvider).valueOrNull?.isComplete ??
        false;
  }
  return ref.watch(accountAuthProvider).valueOrNull?.email != null;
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
    await PrefsCloudWebDavConfigStore(settings.prefs).save(config);
    _ref.invalidate(cloudWebDavConfigProvider);
    // Wait for the new config so a "Sync now" that follows can build the
    // engine immediately instead of reading a loading provider as null.
    await _ref.read(cloudWebDavConfigProvider.future);
    _ref.invalidate(cloudSyncEngineProvider);
  }

  /// Clears WebDAV credentials, passphrase and sync state, and stops the
  /// cloud engine. Local data is kept intact.
  Future<void> clearWebDav() async {
    final settings = await _ref.read(syncSettingsProvider.future);
    await PrefsCloudWebDavConfigStore(settings.prefs).clear();
    await PrefsCloudSyncStateStore(settings.prefs).clear();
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

  Future<bool> syncNow() async {
    final engine = _ref.read(cloudSyncEngineProvider);
    if (engine == null) return false;
    return engine.syncNow();
  }
}

final cloudSyncControllerProvider = Provider<CloudSyncController>(
  CloudSyncController.new,
);
