import 'dart:async';

import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBiometric implements BiometricAuthenticator {
  bool available = true;
  bool result = true;
  int calls = 0;
  Completer<bool>? pending;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate({required String reason}) {
    calls++;
    final waiting = pending;
    if (waiting != null) return waiting.future;
    return Future<bool>.value(result);
  }
}

class _FakeScreenSecurity implements PrivacyScreenSecurity {
  final List<bool> calls = <bool>[];

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
  }
}

class _Surfaces {
  int reconciles = 0;
  int widgets = 0;

  PrivacyLockSurfaces get value => PrivacyLockSurfaces(
    reconcileNotifications: () async => reconciles++,
    refreshWidget: () async => widgets++,
  );
}

const _pin = '1234';
const _iterations = 200;

String _pinHash(String pin) => hashPin(pin, iterations: _iterations);

void main() {
  late _FakeBiometric biometric;
  late _FakeScreenSecurity screen;
  late _Surfaces surfaces;
  late PrivacyLockStore store;
  late ProviderContainer container;

  void setUpState({
    Map<String, Object> prefs = const {},
    Map<String, String> secure = const {},
  }) {
    SharedPreferences.setMockInitialValues(Map<String, Object>.from(prefs));
    FlutterSecureStorage.setMockInitialValues(Map<String, String>.from(secure));
    biometric = _FakeBiometric();
    screen = _FakeScreenSecurity();
    surfaces = _Surfaces();
    store = const PrivacyLockStore().withIterationsForTest(_iterations);
    container = ProviderContainer(
      overrides: [
        privacyLockStoreProvider.overrideWithValue(store),
        biometricAuthenticatorProvider.overrideWithValue(biometric),
        privacyScreenSecurityProvider.overrideWithValue(screen),
        privacyLockSurfacesProvider.overrideWithValue(surfaces.value),
      ],
    );
    addTearDown(container.dispose);
  }

  PrivacyLockNotifier notifier() =>
      container.read(privacyLockProvider.notifier);

  PrivacyLockState state() => container.read(privacyLockProvider);

  Map<String, Object> enabledPrefs({bool biometricEnabled = false}) => {
    privacyLockEnabledPrefKey: true,
    if (biometricEnabled) privacyLockBiometricPrefKey: true,
  };

  Map<String, String> pinStorage() => {kPrivacyPinHashKey: _pinHash(_pin)};

  group('initialize', () {
    test('disabled lock initializes unlocked and calls no surfaces', () async {
      setUpState();
      await notifier().initialize();
      expect(state().initialized, isTrue);
      expect(state().enabled, isFalse);
      expect(state().locked, isFalse);
      expect(screen.calls, isEmpty);
      expect(surfaces.reconciles, 0);
      expect(surfaces.widgets, 0);
    });

    test('cold start with enabled lock is always locked', () async {
      setUpState(
        prefs: {
          ...enabledPrefs(),
          // Even a stale "unlocked" marker from the previous process must not
          // leak across a cold start.
          privacyLockLockedPrefKey: false,
        },
        secure: pinStorage(),
      );
      await notifier().initialize();
      expect(state().enabled, isTrue);
      expect(state().locked, isTrue);
      expect(await store.isLocked(), isTrue);
      expect(screen.calls, contains(true));
      expect(surfaces.reconciles, 1);
      expect(surfaces.widgets, 1);
    });

    test('enabled marker without a PIN hash fails open and clears state', () async {
      setUpState(prefs: enabledPrefs());
      await notifier().initialize();
      expect(state().enabled, isFalse);
      expect(state().locked, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(privacyLockEnabledPrefKey), isNull);
      expect(await store.hasPin(), isFalse);
    });

    test('biometric availability is resolved when biometrics are enabled', () async {
      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      biometric.available = true;
      await notifier().initialize();
      expect(state().biometricEnabled, isTrue);
      expect(state().biometricAvailable, isTrue);

      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      biometric.available = false;
      await notifier().initialize();
      expect(state().biometricEnabled, isTrue);
      expect(state().biometricAvailable, isFalse);
      // Availability may be transient; the preference is not erased.
      expect(await store.isBiometricEnabled(), isTrue);
    });

    test('waitUntilUnlocked parks until PIN unlock and then completes', () async {
      setUpState(prefs: enabledPrefs(), secure: pinStorage());
      var resumed = false;
      final waiter = notifier().waitUntilUnlocked().then((_) {
        resumed = true;
      });
      await pumpEventQueue(times: 20);
      expect(resumed, isFalse);
      expect(state().locked, isTrue);

      expect(await notifier().unlockWithPin('9999'), isFalse);
      await pumpEventQueue(times: 5);
      expect(resumed, isFalse);

      expect(await notifier().unlockWithPin(_pin), isTrue);
      await waiter;
      expect(resumed, isTrue);
      expect(state().locked, isFalse);
    });

    test('waitUntilUnlocked returns immediately when disabled', () async {
      setUpState();
      await notifier().waitUntilUnlocked();
      expect(state().initialized, isTrue);
    });
  });

  group('PIN unlock', () {
    test('wrong PIN reports wrongPin and stays locked; correct PIN unlocks', () async {
      setUpState(prefs: enabledPrefs(), secure: pinStorage());
      await notifier().initialize();

      expect(await notifier().unlockWithPin('0000'), isFalse);
      expect(state().locked, isTrue);
      expect(state().error, PrivacyLockError.wrongPin);

      expect(await notifier().unlockWithPin('12'), isFalse);
      expect(state().error, PrivacyLockError.invalidPin);

      expect(await notifier().unlockWithPin(_pin), isTrue);
      expect(state().locked, isFalse);
      expect(state().error, isNull);
      expect(await store.isLocked(), isFalse);
      expect(surfaces.reconciles, 2);
      expect(surfaces.widgets, 2);
    });

    test('clearError removes a stale error copy', () async {
      setUpState(prefs: enabledPrefs(), secure: pinStorage());
      await notifier().initialize();
      await notifier().unlockWithPin('0000');
      expect(state().error, PrivacyLockError.wrongPin);
      notifier().clearError();
      expect(state().error, isNull);
    });
  });

  group('biometric unlock', () {
    test('succeeds when enabled and available', () async {
      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      await notifier().initialize();
      expect(state().biometricAvailable, isTrue);
      expect(await notifier().unlockWithBiometric(reason: 'unlock'), isTrue);
      expect(biometric.calls, 1);
      expect(state().locked, isFalse);
      expect(state().authenticating, isFalse);
      expect(state().error, isNull);
    });

    test('failure keeps the lock and reports biometricFailed', () async {
      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      await notifier().initialize();
      biometric.result = false;
      expect(await notifier().unlockWithBiometric(reason: 'unlock'), isFalse);
      expect(state().locked, isTrue);
      expect(state().authenticating, isFalse);
      expect(state().error, PrivacyLockError.biometricFailed);
    });

    test('disabled or unavailable biometrics do not invoke the prompt', () async {
      setUpState(prefs: enabledPrefs(), secure: pinStorage());
      await notifier().initialize();
      expect(await notifier().unlockWithBiometric(reason: 'unlock'), isFalse);
      expect(state().error, PrivacyLockError.biometricUnavailable);
      expect(biometric.calls, 0);

      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      biometric.available = false;
      await notifier().initialize();
      expect(await notifier().unlockWithBiometric(reason: 'unlock'), isFalse);
      expect(state().error, PrivacyLockError.biometricUnavailable);
      expect(biometric.calls, 0);
    });

    test('paused during authentication does not false-lock or re-run surfaces', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      setUpState(
        prefs: enabledPrefs(biometricEnabled: true),
        secure: pinStorage(),
      );
      await notifier().initialize();
      final beforeReconciles = surfaces.reconciles;
      final beforeWidgets = surfaces.widgets;

      biometric.pending = Completer<bool>();
      final unlock = notifier().unlockWithBiometric(reason: 'unlock');
      await pumpEventQueue(times: 5);
      expect(state().authenticating, isTrue);

      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(state().showAppSwitcherCover, isTrue);
      expect(surfaces.reconciles, beforeReconciles);
      expect(surfaces.widgets, beforeWidgets);

      await notifier().onLifecycleChanged(AppLifecycleState.resumed);
      expect(state().showAppSwitcherCover, isFalse);

      biometric.pending!.complete(true);
      expect(await unlock, isTrue);
      expect(state().locked, isFalse);
      expect(state().authenticating, isFalse);
      expect(surfaces.reconciles, beforeReconciles + 1);
      expect(surfaces.widgets, beforeWidgets + 1);
    });
  });

  group('lifecycle locking', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
    });

    test('inactive shows the app switcher cover without locking; paused locks', () async {
      setUpState();
      await notifier().initialize();
      expect(await notifier().enable(pin: _pin), isTrue);
      expect(state().locked, isFalse);
      final baseReconciles = surfaces.reconciles;

      await notifier().onLifecycleChanged(AppLifecycleState.inactive);
      expect(state().showAppSwitcherCover, isTrue);
      expect(state().locked, isFalse);

      await notifier().onLifecycleChanged(AppLifecycleState.resumed);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isFalse);

      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(state().showAppSwitcherCover, isTrue);
      expect(state().locked, isTrue);
      expect(await store.isLocked(), isTrue);
      expect(surfaces.reconciles, baseReconciles + 1);

      await notifier().onLifecycleChanged(AppLifecycleState.resumed);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isTrue);

      // Already locked: another pause must not re-run surfaces.
      final reconcilesWhileLocked = surfaces.reconciles;
      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(surfaces.reconciles, reconcilesWhileLocked);
    });

    test('disabled lock ignores focus loss and pause', () async {
      setUpState();
      await notifier().initialize();
      await notifier().onLifecycleChanged(AppLifecycleState.inactive);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isFalse);
      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isFalse);
    });

    test('desktop focus loss never covers or locks; pause still locks', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      setUpState();
      await notifier().initialize();
      expect(await notifier().enable(pin: _pin), isTrue);

      await notifier().onLifecycleChanged(AppLifecycleState.inactive);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isFalse);
      await notifier().onLifecycleChanged(AppLifecycleState.hidden);
      expect(state().showAppSwitcherCover, isFalse);
      expect(state().locked, isFalse);

      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(state().locked, isTrue);
    });

    test('desktop hidden locks immediately when lockOnHidden is enabled', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      setUpState();
      await notifier().initialize();
      expect(await notifier().enable(pin: _pin), isTrue);
      await notifier().setLockOnHidden(true);
      expect(state().lockOnHidden, isTrue);
      final baseReconciles = surfaces.reconciles;

      await notifier().onLifecycleChanged(AppLifecycleState.hidden);
      expect(state().locked, isTrue);
      expect(state().showAppSwitcherCover, isFalse);
      expect(await store.isLocked(), isTrue);
      expect(surfaces.reconciles, baseReconciles + 1);
    });

    test('lockNow locks only when enabled and notifies without switcher cover', () async {
      setUpState();
      await notifier().initialize();
      final states = <PrivacyLockState>[];
      container.listen<PrivacyLockState>(
        privacyLockProvider,
        (_, next) => states.add(next),
      );

      // Disabled: no-op.
      await notifier().lockNow();
      expect(state().locked, isFalse);
      expect(surfaces.reconciles, 0);
      expect(states, isEmpty);

      // Enabled: locks immediately with interactive lock screen (no cover).
      expect(await notifier().enable(pin: _pin), isTrue);
      final baseReconciles = surfaces.reconciles;
      await notifier().lockNow();
      expect(state().locked, isTrue);
      expect(state().showAppSwitcherCover, isFalse);
      expect(await store.isLocked(), isTrue);
      expect(surfaces.reconciles, baseReconciles + 1);
      expect(states.last.locked, isTrue);

      // Calling lockNow again while already locked does not re-run surfaces.
      await notifier().lockNow();
      expect(surfaces.reconciles, baseReconciles + 1);
    });
  });

  group('enable / change / disable', () {
    test('enable stores only a salted hash and keeps the current session open', () async {
      setUpState();
      await notifier().initialize();
      expect(await notifier().enable(pin: '12'), isFalse);
      expect(state().error, PrivacyLockError.invalidPin);

      expect(await notifier().enable(pin: _pin), isTrue);
      expect(state().enabled, isTrue);
      expect(state().locked, isFalse);
      expect(state().biometricEnabled, isFalse);
      expect(state().biometricAvailable, isTrue);
      expect(screen.calls, contains(true));
      expect(surfaces.reconciles, 1);
      expect(surfaces.widgets, 1);
      expect(await store.isEnabled(), isTrue);
      expect(await store.isLocked(), isFalse);
      final stored = await const FlutterSecureStorage().read(
        key: kPrivacyPinHashKey,
      );
      expect(stored, isNotNull);
      expect(stored, isNot(_pin));
      expect(stored!, startsWith('$kPinHashScheme\$$_iterations\$'));
      expect(verifyPin(_pin, stored), isTrue);
      // Enabling twice is rejected.
      expect(await notifier().enable(pin: '5678'), isFalse);
    });

    test('changePin requires the current PIN and validates the new format', () async {
      setUpState();
      await notifier().initialize();
      await notifier().enable(pin: _pin);

      expect(
        await notifier().changePin(currentPin: '0000', newPin: '5678'),
        isFalse,
      );
      expect(state().error, PrivacyLockError.wrongPin);
      expect(
        await notifier().changePin(currentPin: _pin, newPin: '12'),
        isFalse,
      );
      expect(state().error, PrivacyLockError.invalidPin);
      expect(await store.verifyPin(_pin), isTrue);

      expect(
        await notifier().changePin(currentPin: _pin, newPin: '5678'),
        isTrue,
      );
      expect(state().error, isNull);
      expect(await store.verifyPin(_pin), isFalse);
      expect(await store.verifyPin('5678'), isTrue);
    });

    test('disable verifies the PIN, clears artifacts and releases deep-link waiters', () async {
      setUpState();
      await notifier().initialize();
      await notifier().enable(pin: _pin);
      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      var released = false;
      final waiter = notifier().waitUntilUnlocked().then((_) {
        released = true;
      });
      await pumpEventQueue(times: 10);
      expect(released, isFalse);

      expect(await notifier().disable(pin: '0000'), isFalse);
      expect(state().enabled, isTrue);
      expect(state().error, PrivacyLockError.wrongPin);
      expect(released, isFalse);

      final reconcilesBefore = surfaces.reconciles;
      expect(await notifier().disable(pin: _pin), isTrue);
      await waiter;
      expect(released, isTrue);
      expect(state().enabled, isFalse);
      expect(state().locked, isFalse);
      expect(state().biometricEnabled, isFalse);
      expect(state().showAppSwitcherCover, isFalse);
      expect(await store.isEnabled(), isFalse);
      expect(await store.hasPin(), isFalse);
      expect(await store.isLocked(), isFalse);
      expect(screen.calls.last, isFalse);
      expect(surfaces.reconciles, reconcilesBefore + 1);
      expect(surfaces.widgets, greaterThanOrEqualTo(2));
    });

    test('biometric toggle requires availability and rejects locked toggles without PIN', () async {
      setUpState();
      await notifier().initialize();
      await notifier().enable(pin: _pin);

      expect(await notifier().setBiometricEnabled(true), isTrue);
      expect(state().biometricEnabled, isTrue);
      expect(await store.isBiometricEnabled(), isTrue);

      expect(await notifier().setBiometricEnabled(false), isTrue);
      expect(state().biometricEnabled, isFalse);
      expect(await store.isBiometricEnabled(), isFalse);

      biometric.available = false;
      expect(await notifier().setBiometricEnabled(true), isFalse);
      expect(state().error, PrivacyLockError.biometricUnavailable);

      biometric.available = true;
      await notifier().onLifecycleChanged(AppLifecycleState.paused);
      expect(state().locked, isTrue);
      expect(await notifier().setBiometricEnabled(true), isFalse);
      expect(state().error, PrivacyLockError.wrongPin);
      expect(
        await notifier().setBiometricEnabled(true, pin: _pin),
        isTrue,
      );
      expect(state().biometricEnabled, isTrue);
    });
  });
}

extension on PrivacyLockStore {
  PrivacyLockStore withIterationsForTest(int iterations) =>
      PrivacyLockStore(iterations: iterations);
}
