import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/providers/account_provider.dart';
import 'package:dayspark/domain/providers/background_sync_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/domain/providers/sync_client_provider.dart';
import 'package:dayspark/domain/sync/background_sync.dart';
import 'package:dayspark/domain/sync/cloud/cloud_sync_settings.dart';

class _RecordingScheduler implements BackgroundSyncScheduler {
  final List<bool> calls = [];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
  }

  @override
  Future<bool> isRegistered() async => calls.isNotEmpty && calls.last;
}

class _StubAccountNotifier extends AccountAuthNotifier {
  _StubAccountNotifier(this.initial);

  final AccountAuthState initial;

  @override
  Future<AccountAuthState> build() async => initial;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingScheduler scheduler;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    scheduler = _RecordingScheduler();
  });

  /// Mirrors the app: the runtime provider is watched for the app's lifetime
  /// (here a listener keeps it alive), and every gate provider must have
  /// resolved before the provider acts.
  Future<void> settle() async {
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<ProviderContainer> startRuntime({
    required String? baseUrl,
    required AccountAuthState account,
    required bool syncFlag,
    CloudSyncSource? source,
  }) async {
    final container = ProviderContainer(
      overrides: [
        backgroundSyncSchedulerProvider.overrideWithValue(scheduler),
        syncSettingsProvider.overrideWith(
          (ref) async => SyncSettings(
            prefs: await SharedPreferences.getInstance(),
            baseUrl: baseUrl,
            deviceId: 'device-under-test',
            source: source,
          ),
        ),
        accountAuthProvider.overrideWith(() => _StubAccountNotifier(account)),
        featureFlagsProvider.overrideWith(
          (ref) async => FeatureFlags({FeatureFlag.sync: syncFlag}),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(syncSettingsProvider.future);
    await container.read(accountAuthProvider.future);
    await container.read(featureFlagsProvider.future);
    container.listen(backgroundSyncRuntimeProvider, (_, __) {});
    await settle();
    return container;
  }

  test('signed in with a server and the flag on registers once', () async {
    await startRuntime(
      baseUrl: 'https://sync.example',
      account: const AccountAuthState(email: 'me@example.com'),
      syncFlag: true,
    );

    expect(scheduler.calls, [true]);
  });

  test('any missing gate cancels instead of arming', () async {
    final cases = <(String?, AccountAuthState, bool, CloudSyncSource?)>[
      (null, const AccountAuthState(email: 'me@example.com'), true, null),
      ('https://sync.example', const AccountAuthState(), true, null),
      (
        'https://sync.example',
        const AccountAuthState(email: 'me@example.com'),
        false,
        null,
      ),
      (
        'https://sync.example',
        const AccountAuthState(email: 'me@example.com'),
        true,
        CloudSyncSource.webdav,
      ),
    ];
    for (final (baseUrl, account, flag, source) in cases) {
      scheduler = _RecordingScheduler();
      await startRuntime(
        baseUrl: baseUrl,
        account: account,
        syncFlag: flag,
        source: source,
      );

      expect(
        scheduler.calls,
        [false],
        reason: 'gates: $baseUrl / ${account.email} / $flag / $source',
      );
    }
  });

  test('switching from server to webdav cancels the task', () async {
    final container = ProviderContainer(
      overrides: [
        backgroundSyncSchedulerProvider.overrideWithValue(scheduler),
        syncSettingsProvider.overrideWith(
          (ref) async {
            final prefs = await SharedPreferences.getInstance();
            return SyncSettings(
              prefs: prefs,
              baseUrl: 'https://sync.example',
              deviceId: 'device-under-test',
              source: PrefsCloudSyncSourceStore(prefs).read(),
            );
          },
        ),
        accountAuthProvider.overrideWith(
          () => _StubAccountNotifier(
            const AccountAuthState(email: 'me@example.com'),
          ),
        ),
        featureFlagsProvider.overrideWith(
          (ref) async => FeatureFlags({FeatureFlag.sync: true}),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(syncSettingsProvider.future);
    await container.read(accountAuthProvider.future);
    await container.read(featureFlagsProvider.future);
    container.listen(backgroundSyncRuntimeProvider, (_, __) {});
    await settle();
    expect(scheduler.calls, [true]);

    final prefs = await SharedPreferences.getInstance();
    await PrefsCloudSyncSourceStore(prefs).write(CloudSyncSource.webdav);
    container.invalidate(syncSettingsProvider);
    await container.read(syncSettingsProvider.future);
    await settle();

    expect(scheduler.calls, [true, false]);
  });

  test('logout after login cancels the task', () async {
    final container = await startRuntime(
      baseUrl: 'https://sync.example',
      account: const AccountAuthState(email: 'me@example.com'),
      syncFlag: true,
    );
    expect(scheduler.calls, [true]);

    // AccountAuthNotifier.logout() clears the email and the sync flag.
    container.read(accountAuthProvider.notifier).state =
        const AsyncData(AccountAuthState());
    await settle();

    expect(scheduler.calls, [true, false]);
  });

  test('repeated rebuilds do not resubmit the OS task', () async {
    final container = await startRuntime(
      baseUrl: 'https://sync.example',
      account: const AccountAuthState(email: 'me@example.com'),
      syncFlag: true,
    );
    for (var i = 0; i < 3; i++) {
      container.invalidate(backgroundSyncRuntimeProvider);
      container.listen(backgroundSyncRuntimeProvider, (_, __) {});
      await settle();
    }
    expect(scheduler.calls, [true]);
  });
}
