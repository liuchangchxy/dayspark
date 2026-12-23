import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/domain/providers/record_bus_provider.dart';
import 'package:dayspark/infrastructure/platform/alarm_service.dart';

typedef AlarmToggle = Future<void> Function(bool enabled);

/// Single entry point for the reminder-ringing switch.
///
/// OFF returns as soon as the preference is saved; the native clear continues
/// behind the UI. Both directions ask the reconciler to converge afterwards:
/// ON re-arms existing reminders without editing a Todo, and OFF re-creates
/// ordinary notifications so reminders keep being delivered.
final alarmToggleProvider = Provider<AlarmToggle>((ref) {
  return (enabled) async {
    await AlarmService.setEnabled(enabled);
    await ref.read(reminderReconcilerProvider).onAlarmEnabled();
  };
});
