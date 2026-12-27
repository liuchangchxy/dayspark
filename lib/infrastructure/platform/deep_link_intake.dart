import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/platform_target.dart';

/// Receives Android `ACTION_VIEW` `dayspark://` deep links via
/// `MainActivity`'s `com.dayspark.app/deep_link` channel.
///
/// Cold-start and cold-kill relaunch intents (`onNewIntent` arriving while Dart
/// is still booting before `runApp` mounts the router) are buffered natively
/// until [consumeInitial] is called once after the listener is registered.
abstract interface class DeepLinkIntake {
  /// Pending deep-link URI that launched or relaunched the app, if any.
  /// Consumed once and marks the native side ready to stream live links.
  Future<String?> consumeInitial();

  /// Foreground deliveries while the app is already running.
  void setListener(void Function(String uri)? listener);
}

class PlatformDeepLinkIntake implements DeepLinkIntake {
  const PlatformDeepLinkIntake();

  static const MethodChannel _channel = MethodChannel(
    'com.dayspark.app/deep_link',
  );

  @override
  Future<String?> consumeInitial() async {
    if (kIsWeb || !isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('consumeInitialDeepLink');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('deep link intake failed: ${error.code}');
      return null;
    }
  }

  @override
  void setListener(void Function(String uri)? listener) {
    if (kIsWeb || !isAndroid) return;
    if (listener == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink') {
        final uri = call.arguments;
        if (uri is String) listener(uri);
      }
      return null;
    });
  }
}

class NoopDeepLinkIntake implements DeepLinkIntake {
  const NoopDeepLinkIntake();

  @override
  Future<String?> consumeInitial() async => null;

  @override
  void setListener(void Function(String uri)? listener) {}
}

final deepLinkIntakeProvider = Provider<DeepLinkIntake>(
  (ref) => const PlatformDeepLinkIntake(),
);
