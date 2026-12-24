import 'dart:ui' show Locale;

import '../../l10n/r9_privacy_strings.dart';
import 'privacy_lock_store.dart';

/// Single source of truth for hiding notification previews while the privacy
/// lock is enabled. Payload and action metadata are never touched here.
class NotificationMasking {
  const NotificationMasking();

  Future<bool> isActive() => const PrivacyLockStore().isEnabled();

  String title(String raw, {required bool active, required Locale locale}) =>
      active ? R9PrivacyStrings(locale).notificationLockedTitle : raw;

  String body(String raw, {required bool active, required Locale locale}) =>
      active ? R9PrivacyStrings(locale).notificationLockedBody : raw;
}
