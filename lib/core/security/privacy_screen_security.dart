import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../utils/platform_target.dart';

/// Toggles OS-level screenshot / recent-task protection (Android FLAG_SECURE).
abstract class PrivacyScreenSecurity {
  Future<void> setEnabled(bool enabled);
}

class PlatformPrivacyScreenSecurity implements PrivacyScreenSecurity {
  const PlatformPrivacyScreenSecurity();

  static const MethodChannel _channel = MethodChannel(
    'com.dayspark.app/privacy',
  );

  @override
  Future<void> setEnabled(bool enabled) async {
    if (!isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setSecure', {'secure': enabled});
    } on MissingPluginException {
      // Desktop test hosts and non-Android platforms have no native handler.
    } on PlatformException catch (error) {
      debugPrint('privacy screen security failed: ${error.code}');
    }
  }
}

class NoopPrivacyScreenSecurity implements PrivacyScreenSecurity {
  const NoopPrivacyScreenSecurity();

  @override
  Future<void> setEnabled(bool enabled) async {}
}
