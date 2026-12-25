import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/platform_target.dart';

/// Opens the OS screen where this app's notification permission can be turned
/// back on after the user denied it.
abstract interface class AppSettingsOpener {
  Future<bool> openNotificationSettings();
}

class PlatformAppSettingsOpener implements AppSettingsOpener {
  const PlatformAppSettingsOpener();

  static const MethodChannel _channel = MethodChannel(
    'com.dayspark.app/app_settings',
  );

  @override
  Future<bool> openNotificationSettings() async {
    if (kIsWeb || (!isAndroid && !isIOS && !isMacOS)) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openNotificationSettings',
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('app settings opener failed: ${error.code}');
      return false;
    }
  }
}

class NoopAppSettingsOpener implements AppSettingsOpener {
  const NoopAppSettingsOpener();

  @override
  Future<bool> openNotificationSettings() async => false;
}

final appSettingsOpenerProvider = Provider<AppSettingsOpener>(
  (ref) => const PlatformAppSettingsOpener(),
);
