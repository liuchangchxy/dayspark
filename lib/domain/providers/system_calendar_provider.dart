import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/system_calendar_service.dart';

const _systemCalendarDisabledIdsKey = 'system_calendar_disabled_ids';

final systemCalendarServiceProvider = Provider<SystemCalendarService>(
  (ref) => const SystemCalendarService(),
);

/// Calendar ids the user hid from the read-only view, persisted locally only
/// (never synced). Null while the stored preference is loading.
class SystemCalendarEnabledNotifier extends Notifier<Set<String>?> {
  @override
  Set<String>? build() {
    Future.microtask(_load);
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_systemCalendarDisabledIdsKey) ?? const [];
      state = raw.toSet();
    } catch (_) {
      state = const {};
    }
  }

  bool isEnabled(String calendarId) => !(state ?? const {}).contains(calendarId);

  Future<void> setEnabled(String calendarId, bool enabled) async {
    final next = {...(state ?? const <String>{})};
    if (enabled) {
      next.remove(calendarId);
    } else {
      next.add(calendarId);
    }
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_systemCalendarDisabledIdsKey, next.toList());
    } catch (_) {
      // Preference persistence is best-effort; the in-memory toggle still works.
    }
  }
}

final systemCalendarEnabledProvider =
    NotifierProvider<SystemCalendarEnabledNotifier, Set<String>?>(
      SystemCalendarEnabledNotifier.new,
    );

class SystemCalendarSnapshot {
  const SystemCalendarSnapshot({
    required this.access,
    required this.calendars,
    required this.events,
  });

  final SystemCalendarAccess access;
  final List<ExternalCalendarInfo> calendars;
  final List<ExternalCalendarEvent> events;
}

/// Upcoming system calendar events for the UI. Reads live from the platform
/// calendar; nothing is stored in the database or outbox.
final systemCalendarSnapshotProvider =
    FutureProvider.autoDispose<SystemCalendarSnapshot>((ref) async {
      final service = ref.watch(systemCalendarServiceProvider);
      final disabled = ref.watch(systemCalendarEnabledProvider) ?? const {};
      final access = await service.checkAccess();
      if (access != SystemCalendarAccess.granted) {
        return SystemCalendarSnapshot(
          access: access,
          calendars: const [],
          events: const [],
        );
      }
      final calendars = await service.listCalendars();
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, now.day);
      final end = DateTime(now.year, now.month, now.day + 7);
      final events = await service.listEvents(start, end);
      final visible = [
        for (final event in events)
          if (!disabled.contains(event.calendarId)) event,
      ]..sort((a, b) => a.start.compareTo(b.start));
      return SystemCalendarSnapshot(
        access: access,
        calendars: calendars,
        events: visible,
      );
    });

/// Busy intervals from enabled system calendars, used by the scheduler.
Future<List<({DateTime start, DateTime end})>> loadSystemCalendarBusy(
  Ref ref,
  DateTime start,
  DateTime end,
) async {
  try {
    final service = ref.read(systemCalendarServiceProvider);
    final access = await service.checkAccess();
    if (access != SystemCalendarAccess.granted) return const [];
    final disabled =
        ref.read(systemCalendarEnabledProvider) ?? const <String>{};
    final events = await service.listEvents(start, end);
    return [
      for (final event in events)
        if (!disabled.contains(event.calendarId) &&
            event.end.isAfter(event.start))
          (start: event.start, end: event.end),
    ];
  } catch (_) {
    return const [];
  }
}
