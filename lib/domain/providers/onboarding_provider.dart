import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preference recording that the first-run onboarding was seen or skipped.
const kOnboardingSeenPrefKey = 'r9_onboarding_seen';

/// `null` until the stored preference is restored; `false` means the first-run
/// onboarding should be shown; `true` means it was already seen or skipped.
final onboardingSeenProvider =
    NotifierProvider<OnboardingSeenNotifier, bool?>(
      OnboardingSeenNotifier.new,
    );

class OnboardingSeenNotifier extends Notifier<bool?> {
  bool _disposed = false;

  @override
  bool? build() {
    ref.onDispose(() => _disposed = true);
    Future.microtask(_restore);
    return null;
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || state != null) return;
      state = prefs.getBool(kOnboardingSeenPrefKey) ?? false;
    } catch (error) {
      debugPrint('onboarding: restore failed: $error');
      if (!_disposed && state == null) state = true;
    }
  }

  /// Marks the guide as seen (finished or skipped) and persists it.
  Future<void> markSeen() async {
    state = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kOnboardingSeenPrefKey, true);
    } catch (error) {
      debugPrint('onboarding: save failed: $error');
    }
  }

  /// Re-opens the guide from Settings without losing the stored preference;
  /// the preference is written again when the guide is dismissed.
  void replay() {
    state = false;
  }
}
