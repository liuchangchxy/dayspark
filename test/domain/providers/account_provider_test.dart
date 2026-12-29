import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/cloud_sync_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';
import 'package:dayspark/domain/sync/sync_api_client.dart';
import 'package:dayspark/domain/sync/sync_config.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemoryTokenStore implements SyncTokenStore {
  String? access;
  String? refresh;

  @override
  Future<String?> readAccessToken() async => access;

  @override
  Future<String?> readRefreshToken() async => refresh;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    access = accessToken;
    refresh = refreshToken;
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
  }
}

class _FakeAuthApi implements AuthApi {
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async => const AuthSession(
    userId: 'user-1',
    accessToken: 'acc-1',
    refreshToken: 'ref-1',
  );

  @override
  Future<AuthSession> register({
    required String email,
    required String password,
  }) async => const AuthSession(
    userId: 'user-1',
    accessToken: 'acc-1',
    refreshToken: 'ref-1',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'SB-07: logout from cloud source clears cloud state, snapshots, and invalidates cloudSyncEngineProvider',
    () async {
      SharedPreferences.setMockInitialValues({
        'cloud_sync_source': CloudSyncSource.webdav.name,
        'account_email': 'alice@example.com',
      });
      final prefs = await SharedPreferences.getInstance();
      final stateStore = PrefsCloudSyncStateStore(prefs);
      final snapshots = PrefsSyncSnapshotStore(prefs);
      await stateStore.writeEtag('"etag-1"');
      await stateStore.markProvisioned();
      await snapshots.write(
        'todo-1',
        const SyncSnapshot(rev: 2, payload: {'summary': 'cloud'}),
      );

      final tokens = _MemoryTokenStore()
        ..access = 'acc'
        ..refresh = 'ref';
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      var cloudEngineBuilds = 0;
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncTokenStoreProvider.overrideWithValue(tokens),
          accountAuthApiFactoryProvider.overrideWithValue((_) => _FakeAuthApi()),
          cloudSyncEngineProvider.overrideWith((ref) {
            cloudEngineBuilds++;
            return null;
          }),
        ],
      );
      addTearDown(container.dispose);

      // Prime providers.
      container.read(cloudSyncEngineProvider);
      expect(cloudEngineBuilds, 1);

      await container.read(accountAuthProvider.notifier).logout();

      expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.daysparkServer);
      expect(await stateStore.readEtag(), isNull);
      expect(await stateStore.isProvisioned(), isFalse);
      expect(await snapshots.read('todo-1'), isNull);
      expect(tokens.refresh, isNull);

      container.read(cloudSyncEngineProvider);
      expect(cloudEngineBuilds, 2);
    },
  );

  test(
    'SB-07: first server login from cloud source (previousIdentity == null) resets cloud state/snapshots and switches to daysparkServer',
    () async {
      SharedPreferences.setMockInitialValues({
        'cloud_sync_source': CloudSyncSource.webdav.name,
      });
      final prefs = await SharedPreferences.getInstance();
      final stateStore = PrefsCloudSyncStateStore(prefs);
      final cursorStore = PrefsSyncCursorStore(prefs);
      final snapshots = PrefsSyncSnapshotStore(prefs);
      await stateStore.writeEtag('"cloud-etag"');
      await stateStore.markProvisioned();
      await cursorStore.write(42);
      await snapshots.write(
        'todo-1',
        const SyncSnapshot(rev: 3, payload: {'summary': 'from webdav'}),
      );

      final tokens = _MemoryTokenStore();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      var cloudEngineBuilds = 0;
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          syncTokenStoreProvider.overrideWithValue(tokens),
          accountAuthApiFactoryProvider.overrideWithValue((_) => _FakeAuthApi()),
          cloudSyncEngineProvider.overrideWith((ref) {
            cloudEngineBuilds++;
            return null;
          }),
          syncEngineProvider.overrideWithValue(null),
        ],
      );
      addTearDown(container.dispose);

      container.read(cloudSyncEngineProvider);
      expect(cloudEngineBuilds, 1);

      await container
          .read(accountAuthProvider.notifier)
          .login(
            serverUrl: 'https://sync.example.com',
            email: 'alice@example.com',
            password: 'password123',
          );

      expect(PrefsCloudSyncSourceStore(prefs).read(), CloudSyncSource.daysparkServer);
      expect(await stateStore.readEtag(), isNull);
      expect(await stateStore.isProvisioned(), isFalse);
      expect(await cursorStore.read(), isNull);
      expect(await snapshots.read('todo-1'), isNull);
      expect(
        prefs.getString(syncIdentityKey),
        'https://sync.example.com|user-1',
      );

      container.read(cloudSyncEngineProvider);
      expect(cloudEngineBuilds, 2);
    },
  );
}
