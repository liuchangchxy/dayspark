import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'pin_hasher.dart' as hasher;

/// Secure-storage key holding the encoded PIN hash. Never plaintext.
const String kPrivacyPinHashKey = 'privacy_pin_hash';

const String privacyLockEnabledPrefKey = 'privacy_lock_enabled';
const String privacyLockBiometricPrefKey = 'privacy_lock_biometric';
const String privacyLockLockedPrefKey = 'privacy_lock_locked';

/// Persistence boundary for the privacy lock.
///
/// The PIN hash lives in `flutter_secure_storage`; non-secret switches live in
/// SharedPreferences. When enabled, the locked marker defaults to `true`, so
/// cold starts and widget refreshes while locked never expose content.
class PrivacyLockStore {
  const PrivacyLockStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
    this.iterations = hasher.kPinDefaultIterations,
  }) : _storage = storage;

  final FlutterSecureStorage _storage;
  final int iterations;

  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(privacyLockEnabledPrefKey) ?? false;
  }

  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (enabled) {
      await prefs.setBool(privacyLockEnabledPrefKey, true);
      await prefs.setBool(privacyLockLockedPrefKey, true);
    } else {
      await prefs.remove(privacyLockEnabledPrefKey);
      await prefs.remove(privacyLockLockedPrefKey);
    }
  }

  /// Whether content must currently be hidden. Disabled lock is never locked.
  Future<bool> isLocked() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(privacyLockEnabledPrefKey) ?? false)) return false;
    return prefs.getBool(privacyLockLockedPrefKey) ?? true;
  }

  Future<void> setLocked(bool locked) async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool(privacyLockEnabledPrefKey) ?? false)) return;
    await prefs.setBool(privacyLockLockedPrefKey, locked);
  }

  Future<bool> isBiometricEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(privacyLockBiometricPrefKey) ?? false;
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (enabled) {
      await prefs.setBool(privacyLockBiometricPrefKey, true);
    } else {
      await prefs.remove(privacyLockBiometricPrefKey);
    }
  }

  Future<bool> hasPin() async {
    final stored = await _storage.read(key: kPrivacyPinHashKey);
    return stored != null && stored.isNotEmpty;
  }

  Future<void> setPin(String pin) async {
    final encoded = hasher.hashPin(pin, iterations: iterations);
    await _storage.write(key: kPrivacyPinHashKey, value: encoded);
  }

  Future<bool> verifyPin(String pin) async {
    final stored = await _storage.read(key: kPrivacyPinHashKey);
    if (stored == null || stored.isEmpty) return false;
    return hasher.verifyPin(pin, stored);
  }

  Future<void> clearPin() async {
    await _storage.delete(key: kPrivacyPinHashKey);
  }

  /// Removes every privacy-lock artifact (PIN hash and preferences).
  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(privacyLockEnabledPrefKey);
    await prefs.remove(privacyLockLockedPrefKey);
    await prefs.remove(privacyLockBiometricPrefKey);
    await _storage.delete(key: kPrivacyPinHashKey);
  }
}
