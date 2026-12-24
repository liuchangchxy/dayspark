import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../utils/platform_target.dart';

/// Thin wrapper over the platform biometric prompt so providers and tests can
/// inject deterministic behaviour.
abstract class BiometricAuthenticator {
  Future<bool> isAvailable();

  Future<bool> authenticate({required String reason});
}

class LocalAuthBiometricAuthenticator implements BiometricAuthenticator {
  LocalAuthBiometricAuthenticator({LocalAuthentication? auth})
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    if (!isAndroid && !isIOS && !isWindows && !isMacOS) return false;
    try {
      final supported = await _auth.isDeviceSupported();
      if (!supported) return false;
      if (await _auth.canCheckBiometrics) return true;
      final available = await _auth.getAvailableBiometrics();
      return available.isNotEmpty;
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> authenticate({required String reason}) async {
    if (!isAndroid && !isIOS && !isWindows && !isMacOS) return false;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException {
      return false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
