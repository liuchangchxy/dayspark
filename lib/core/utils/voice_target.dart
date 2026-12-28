import 'package:flutter/foundation.dart';

/// Platform bucket for voice-input guidance. DaySpark does not record audio
/// itself; the UI only explains which system keyboard or dictation entry the
/// current platform offers.
enum R9VoiceTarget { android, iOS, windows, macOS, linux, web, other }

/// Resolves the guidance bucket from explicit inputs so tests can cover every
/// platform without touching `dart:io` `Platform.*` (forbidden outside
/// `lib/core/utils/platform_target.dart` by the web platform guard).
R9VoiceTarget r9VoiceTargetOn({
  required bool isWeb,
  required TargetPlatform platform,
}) {
  if (isWeb) return R9VoiceTarget.web;
  return switch (platform) {
    TargetPlatform.android => R9VoiceTarget.android,
    TargetPlatform.iOS => R9VoiceTarget.iOS,
    TargetPlatform.windows => R9VoiceTarget.windows,
    TargetPlatform.macOS => R9VoiceTarget.macOS,
    TargetPlatform.linux => R9VoiceTarget.linux,
    TargetPlatform.fuchsia => R9VoiceTarget.other,
  };
}

R9VoiceTarget r9VoiceTarget() =>
    r9VoiceTargetOn(isWeb: kIsWeb, platform: defaultTargetPlatform);
