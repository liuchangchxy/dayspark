import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether finishing every subtask of a to-do completes the parent too.
/// Off by default: completing a parent is a user decision unless opted in.
const kAutoCompleteParentPrefKey = 'auto_complete_parent';

/// Minutes since midnight for the default reminder on new to-dos and events.
/// Absent means no default reminder (the setting can be cleared).
const kDefaultReminderMinutesPrefKey = 'default_reminder_minutes';

class AutoCompleteParentNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(_load);
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getBool(kAutoCompleteParentPrefKey);
      if (stored != null) state = stored;
    } catch (error) {
      debugPrint('auto complete parent preference: $error');
    }
  }

  Future<void> set(bool value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kAutoCompleteParentPrefKey, value);
    } catch (error) {
      debugPrint('auto complete parent preference: $error');
    }
  }
}

final autoCompleteParentProvider =
    NotifierProvider<AutoCompleteParentNotifier, bool>(
      AutoCompleteParentNotifier.new,
    );

/// Minutes since midnight (0–1439), or null when no default reminder is set.
class DefaultReminderTimeNotifier extends Notifier<int?> {
  @override
  int? build() {
    Future.microtask(_load);
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getInt(kDefaultReminderMinutesPrefKey);
      if (stored != null && stored >= 0 && stored < 24 * 60) state = stored;
    } catch (error) {
      debugPrint('default reminder time preference: $error');
    }
  }

  Future<void> set(int? minutes) async {
    state = minutes;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (minutes == null) {
        await prefs.remove(kDefaultReminderMinutesPrefKey);
      } else {
        await prefs.setInt(kDefaultReminderMinutesPrefKey, minutes);
      }
    } catch (error) {
      debugPrint('default reminder time preference: $error');
    }
  }
}

final defaultReminderTimeProvider =
    NotifierProvider<DefaultReminderTimeNotifier, int?>(
      DefaultReminderTimeNotifier.new,
    );

/// The reminder a new record gets when it has no reminders of its own: the
/// default clock time on [anchor]'s day. Returns null when the setting is off,
/// there is no anchor day, or that instant is not in the future.
DateTime? defaultReminderFor({
  required DateTime? anchor,
  required int? minutesOfDay,
  required DateTime now,
}) {
  if (anchor == null || minutesOfDay == null) return null;
  if (minutesOfDay < 0 || minutesOfDay >= 24 * 60) return null;
  final trigger = DateTime(
    anchor.year,
    anchor.month,
    anchor.day,
    minutesOfDay ~/ 60,
    minutesOfDay % 60,
  );
  return trigger.isAfter(now) ? trigger : null;
}

/// Reads the stored default reminder directly. The notifier loads lazily, so
/// a one-shot submit that never watched it could see the initial null.
Future<int?> readDefaultReminderMinutes() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt(kDefaultReminderMinutesPrefKey);
    if (stored != null && stored >= 0 && stored < 24 * 60) return stored;
  } catch (error) {
    debugPrint('default reminder time preference: $error');
  }
  return null;
}
