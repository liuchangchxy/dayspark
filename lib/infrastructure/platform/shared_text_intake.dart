import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/platform_target.dart';

/// Turns text shared from another app into the composer query that opens the
/// L0 quick capture with the text prefilled. Blank text opens nothing.
Map<String, String>? sharedTextComposerQuery(String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  return {'composer': 'todo', 'quickAdd': '1', 'summary': text};
}

/// Receives plain text sent to DaySpark through Android `ACTION_SEND`.
abstract interface class SharedTextIntake {
  /// Text that launched the app, if any. Consumed once.
  Future<String?> consumeInitial();

  /// Foreground deliveries while the app is already running.
  void setListener(void Function(String text)? listener);
}

class PlatformSharedTextIntake implements SharedTextIntake {
  const PlatformSharedTextIntake();

  static const MethodChannel _channel = MethodChannel(
    'com.dayspark.app/share',
  );

  @override
  Future<String?> consumeInitial() async {
    if (kIsWeb || !isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('consumeSharedText');
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('shared text intake failed: ${error.code}');
      return null;
    }
  }

  @override
  void setListener(void Function(String text)? listener) {
    if (kIsWeb || !isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        final text = call.arguments;
        if (text is String) listener?.call(text);
      }
      return null;
    });
  }
}

class NoopSharedTextIntake implements SharedTextIntake {
  const NoopSharedTextIntake();

  @override
  Future<String?> consumeInitial() async => null;

  @override
  void setListener(void Function(String text)? listener) {}
}

final sharedTextIntakeProvider = Provider<SharedTextIntake>(
  (ref) => const PlatformSharedTextIntake(),
);
