import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/domain/providers/home_widget_provider.dart';
import 'package:dayspark/domain/providers/record_bus_provider.dart';

/// Reasons the lock flow can fail, mapped to localized copy in the UI.
enum PrivacyLockError {
  wrongPin,
  invalidPin,
  biometricFailed,
  biometricUnavailable,
}

class PrivacyLockState {
  const PrivacyLockState({
    this.initialized = false,
    this.enabled = false,
    this.locked = false,
    this.biometricEnabled = false,
    this.biometricAvailable = false,
    this.authenticating = false,
    this.showAppSwitcherCover = false,
    this.error,
  });

  final bool initialized;
  final bool enabled;
  final bool locked;
  final bool biometricEnabled;
  final bool biometricAvailable;
  final bool authenticating;
  final bool showAppSwitcherCover;
  final PrivacyLockError? error;

  static const Object _unset = Object();

  PrivacyLockState copyWith({
    bool? initialized,
    bool? enabled,
    bool? locked,
    bool? biometricEnabled,
    bool? biometricAvailable,
    bool? authenticating,
    bool? showAppSwitcherCover,
    Object? error = _unset,
  }) {
    return PrivacyLockState(
      initialized: initialized ?? this.initialized,
      enabled: enabled ?? this.enabled,
      locked: locked ?? this.locked,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      biometricAvailable: biometricAvailable ?? this.biometricAvailable,
      authenticating: authenticating ?? this.authenticating,
      showAppSwitcherCover: showAppSwitcherCover ?? this.showAppSwitcherCover,
      error: identical(error, _unset) ? this.error : error as PrivacyLockError?,
    );
  }
}

/// Side effects that must follow a lock state transition: re-render
/// notifications with/without masked copy and rewrite the widget snapshot.
class PrivacyLockSurfaces {
  const PrivacyLockSurfaces({
    required this.reconcileNotifications,
    required this.refreshWidget,
  });

  final Future<void> Function() reconcileNotifications;
  final Future<void> Function() refreshWidget;

  Future<void> apply() async {
    try {
      await reconcileNotifications();
    } catch (error) {
      debugPrint('privacy lock: reconcile failed: $error');
    }
    try {
      await refreshWidget();
    } catch (error) {
      debugPrint('privacy lock: widget refresh failed: $error');
    }
  }
}

final privacyLockStoreProvider = Provider<PrivacyLockStore>(
  (ref) => const PrivacyLockStore(),
);

final biometricAuthenticatorProvider = Provider<BiometricAuthenticator>(
  (ref) => LocalAuthBiometricAuthenticator(),
);

final biometricAvailableProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(biometricAuthenticatorProvider).isAvailable(),
);

final privacyScreenSecurityProvider = Provider<PrivacyScreenSecurity>(
  (ref) => const PlatformPrivacyScreenSecurity(),
);

final privacyLockSurfacesProvider = Provider<PrivacyLockSurfaces>((ref) {
  return PrivacyLockSurfaces(
    reconcileNotifications: () =>
        ref.read(reminderReconcilerProvider).reconcileAll(),
    refreshWidget: () => ref.read(updateHomeWidgetProvider)(),
  );
});

final privacyLockProvider =
    NotifierProvider<PrivacyLockNotifier, PrivacyLockState>(
      PrivacyLockNotifier.new,
    );

class PrivacyLockNotifier extends Notifier<PrivacyLockState> {
  Future<void>? _initializing;
  Completer<void>? _unlockCompleter;
  bool _pausedDuringAuthentication = false;

  PrivacyLockStore get _store => ref.read(privacyLockStoreProvider);
  BiometricAuthenticator get _biometric =>
      ref.read(biometricAuthenticatorProvider);
  PrivacyScreenSecurity get _screenSecurity =>
      ref.read(privacyScreenSecurityProvider);
  PrivacyLockSurfaces get _surfaces => ref.read(privacyLockSurfacesProvider);

  @override
  PrivacyLockState build() => const PrivacyLockState();

  /// Loads persisted state. An enabled lock always starts locked (cold start),
  /// regardless of the persisted locked marker.
  Future<void> initialize({bool applySurfaces = true}) {
    if (state.initialized) return Future.value();
    return _initializing ??= _initialize(applySurfaces);
  }

  Future<void> _initialize(bool applySurfaces) async {
    var enabled = false;
    var locked = false;
    var biometricEnabled = false;
    var biometricAvailable = false;
    try {
      enabled = await _store.isEnabled();
      final hasPin = enabled ? await _store.hasPin() : false;
      if (enabled && !hasPin) {
        // Corrupt or half-written state: clear it instead of locking the user
        // out permanently.
        await _store.clearAll();
        enabled = false;
      }
      if (enabled) {
        locked = true;
        biometricEnabled = await _store.isBiometricEnabled();
        if (biometricEnabled) {
          biometricAvailable = await _biometric.isAvailable();
        }
        await _store.setLocked(true);
      }
    } catch (error) {
      debugPrint('privacy lock: initialize failed: $error');
    }
    state = PrivacyLockState(
      initialized: true,
      enabled: enabled,
      locked: locked,
      biometricEnabled: biometricEnabled,
      biometricAvailable: biometricAvailable,
    );
    if (enabled) {
      await _screenSecurity.setEnabled(true);
      if (applySurfaces) {
        await _surfaces.apply();
      }
    }
    if (!locked) _releaseWaiters();
  }

  Future<void> applySurfaces() => _surfaces.apply();

  /// Completes once the app is unlocked (or the lock is disabled). Deep-link
  /// and notification-tap consumers await this before applying navigation.
  Future<void> waitUntilUnlocked() async {
    await initialize();
    if (!state.enabled || !state.locked) return;
    final completer = _unlockCompleter ??= Completer<void>();
    await completer.future;
  }

  Future<void> onLifecycleChanged(AppLifecycleState lifecycle) async {
    if (!state.initialized) return;
    if (lifecycle == AppLifecycleState.resumed) {
      _pausedDuringAuthentication = false;
      state = state.copyWith(showAppSwitcherCover: false);
      return;
    }
    // With the lock disabled there is nothing to hide. Desktop windows lose
    // focus constantly (alt-tab, clicking another window); covering the app on
    // `inactive` there makes the window look blank for no privacy benefit.
    if (!state.enabled) return;
    final coverInAppSwitcher =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    switch (lifecycle) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        if (coverInAppSwitcher) {
          state = state.copyWith(showAppSwitcherCover: true);
        }
      case AppLifecycleState.paused:
        if (coverInAppSwitcher) {
          state = state.copyWith(showAppSwitcherCover: true);
        }
        if (state.authenticating) {
          _pausedDuringAuthentication = true;
        } else if (state.enabled && !state.locked) {
          await _lock();
        }
      case AppLifecycleState.resumed:
        break;
      case AppLifecycleState.detached:
        if (coverInAppSwitcher) {
          state = state.copyWith(showAppSwitcherCover: true);
        }
        if (state.authenticating) {
          _pausedDuringAuthentication = true;
        } else if (state.enabled && !state.locked) {
          await _lock();
        }
    }
  }

  void clearError() {
    if (state.error == null) return;
    state = state.copyWith(error: null);
  }

  Future<bool> unlockWithPin(String pin) async {
    await initialize();
    if (!state.enabled || !state.locked) return true;
    if (!isValidPin(pin)) {
      state = state.copyWith(error: PrivacyLockError.invalidPin);
      return false;
    }
    final ok = await _store.verifyPin(pin);
    if (!ok) {
      state = state.copyWith(error: PrivacyLockError.wrongPin);
      return false;
    }
    await _unlock();
    return true;
  }

  Future<bool> unlockWithBiometric({required String reason}) async {
    await initialize();
    if (!state.enabled || !state.locked) return true;
    if (!state.biometricEnabled || state.authenticating) {
      if (!state.biometricEnabled) {
        state = state.copyWith(error: PrivacyLockError.biometricUnavailable);
      }
      return false;
    }
    var available = state.biometricAvailable;
    if (!available) {
      available = await _biometric.isAvailable();
      state = state.copyWith(biometricAvailable: available);
    }
    if (!available) {
      state = state.copyWith(error: PrivacyLockError.biometricUnavailable);
      return false;
    }
    state = state.copyWith(
      authenticating: true,
      error: null,
    );
    var success = false;
    try {
      success = await _biometric.authenticate(reason: reason);
    } catch (error) {
      debugPrint('privacy lock: biometric failed: $error');
      success = false;
    }
    if (success) {
      _pausedDuringAuthentication = false;
      state = state.copyWith(authenticating: false);
      await _unlock();
      return true;
    }
    state = state.copyWith(authenticating: false);
    if (_pausedDuringAuthentication) {
      _pausedDuringAuthentication = false;
      await _lock();
      state = state.copyWith(error: PrivacyLockError.biometricFailed);
      return false;
    }
    state = state.copyWith(error: PrivacyLockError.biometricFailed);
    return false;
  }

  Future<bool> enable({required String pin}) async {
    await initialize();
    if (state.enabled) return false;
    if (!isValidPin(pin)) {
      state = state.copyWith(error: PrivacyLockError.invalidPin);
      return false;
    }
    final available = await _biometric.isAvailable();
    await _store.setPin(pin);
    await _store.setEnabled(true);
    await _store.setBiometricEnabled(false);
    // The user just set the PIN inside the app, so this session stays open;
    // the next cold start locks.
    await _store.setLocked(false);
    state = state.copyWith(
      enabled: true,
      locked: false,
      biometricEnabled: false,
      biometricAvailable: available,
      error: null,
    );
    await _screenSecurity.setEnabled(true);
    await _surfaces.apply();
    return true;
  }

  Future<bool> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    await initialize();
    if (!state.enabled) return false;
    if (!isValidPin(newPin)) {
      state = state.copyWith(error: PrivacyLockError.invalidPin);
      return false;
    }
    final ok = await _store.verifyPin(currentPin);
    if (!ok) {
      state = state.copyWith(error: PrivacyLockError.wrongPin);
      return false;
    }
    await _store.setPin(newPin);
    state = state.copyWith(error: null);
    return true;
  }

  Future<bool> disable({required String pin}) async {
    await initialize();
    if (!state.enabled) return true;
    final ok = await _store.verifyPin(pin);
    if (!ok) {
      state = state.copyWith(error: PrivacyLockError.wrongPin);
      return false;
    }
    await _store.clearAll();
    state = state.copyWith(
      enabled: false,
      locked: false,
      biometricEnabled: false,
      biometricAvailable: false,
      authenticating: false,
      showAppSwitcherCover: false,
      error: null,
    );
    _releaseWaiters();
    await _screenSecurity.setEnabled(false);
    await _surfaces.apply();
    return true;
  }

  /// Toggles biometric unlock. When [pin] is supplied it is verified first;
  /// toggling while locked without a PIN is rejected.
  Future<bool> setBiometricEnabled(bool enabled, {String? pin}) async {
    await initialize();
    if (!state.enabled) return false;
    if (pin != null) {
      if (!isValidPin(pin)) {
        state = state.copyWith(error: PrivacyLockError.invalidPin);
        return false;
      }
      final ok = await _store.verifyPin(pin);
      if (!ok) {
        state = state.copyWith(error: PrivacyLockError.wrongPin);
        return false;
      }
    } else if (state.locked) {
      state = state.copyWith(error: PrivacyLockError.wrongPin);
      return false;
    }
    if (enabled) {
      final available = await _biometric.isAvailable();
      if (!available) {
        state = state.copyWith(
          biometricAvailable: false,
          error: PrivacyLockError.biometricUnavailable,
        );
        return false;
      }
      await _store.setBiometricEnabled(true);
      state = state.copyWith(
        biometricEnabled: true,
        biometricAvailable: true,
        error: null,
      );
    } else {
      await _store.setBiometricEnabled(false);
      state = state.copyWith(biometricEnabled: false, error: null);
    }
    return true;
  }

  Future<void> _unlock() async {
    await _store.setLocked(false);
    final wasLocked = state.locked;
    state = state.copyWith(
      locked: false,
      authenticating: false,
      showAppSwitcherCover: false,
      error: null,
    );
    if (wasLocked) {
      _releaseWaiters();
      await _surfaces.apply();
    }
  }

  Future<void> _lock() async {
    if (!state.enabled) return;
    final changed = !state.locked;
    await _store.setLocked(true);
    state = state.copyWith(
      locked: true,
      showAppSwitcherCover: true,
      error: null,
    );
    if (changed) {
      await _surfaces.apply();
    }
  }

  void _releaseWaiters() {
    final completer = _unlockCompleter;
    _unlockCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}
