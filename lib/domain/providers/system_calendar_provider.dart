import 'dart:async';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/database_provider.dart';
import '../providers/locale_provider.dart';
import '../providers/record_bus_provider.dart';
import '../records/record_change.dart';
import '../services/system_calendar_service.dart';
import '../services/system_calendar_sync.dart';
import '../../l10n/r9_system_calendar_strings.dart';

const _systemCalendarDisabledIdsKey = 'system_calendar_disabled_ids';
const _systemCalendarSyncEnabledKey = 'system_calendar_sync_enabled';
const _systemCalendarSyncModeKey = 'system_calendar_sync_mode';
const _systemCalendarIdKey = 'system_calendar_id';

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

class SystemCalendarSyncPrefs {
  const SystemCalendarSyncPrefs({
    this.enabled = false,
    this.mode = SystemCalendarSyncMode.sourceOfTruth,
    this.calendarId,
    this.loaded = false,
  });

  final bool enabled;
  final SystemCalendarSyncMode mode;
  final String? calendarId;
  final bool loaded;

  SystemCalendarSyncPrefs copyWith({
    bool? enabled,
    SystemCalendarSyncMode? mode,
    String? calendarId,
    bool clearCalendarId = false,
    bool? loaded,
  }) => SystemCalendarSyncPrefs(
    enabled: enabled ?? this.enabled,
    mode: mode ?? this.mode,
    calendarId: clearCalendarId ? null : (calendarId ?? this.calendarId),
    loaded: loaded ?? this.loaded,
  );
}

class SystemCalendarSyncPrefsNotifier
    extends Notifier<SystemCalendarSyncPrefs> {
  bool _touched = false;

  @override
  SystemCalendarSyncPrefs build() {
    Future.microtask(_load);
    return const SystemCalendarSyncPrefs();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_touched) return;
      state = SystemCalendarSyncPrefs(
        enabled: prefs.getBool(_systemCalendarSyncEnabledKey) ?? false,
        mode: systemCalendarSyncModeFromName(
          prefs.getString(_systemCalendarSyncModeKey),
        ),
        calendarId: prefs.getString(_systemCalendarIdKey),
        loaded: true,
      );
    } catch (_) {
      if (!_touched) state = state.copyWith(loaded: true);
    }
  }

  Future<void> setEnabled(bool enabled) async {
    _touched = true;
    state = state.copyWith(enabled: enabled, loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_systemCalendarSyncEnabledKey, enabled);
    } catch (_) {
      // Best-effort persistence; the in-memory switch still works.
    }
  }

  Future<void> setMode(SystemCalendarSyncMode mode) async {
    _touched = true;
    state = state.copyWith(mode: mode, loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_systemCalendarSyncModeKey, mode.name);
    } catch (_) {}
  }

  Future<void> setCalendarId(String? calendarId) async {
    _touched = true;
    state = calendarId == null
        ? state.copyWith(clearCalendarId: true, loaded: true)
        : state.copyWith(calendarId: calendarId, loaded: true);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (calendarId == null) {
        await prefs.remove(_systemCalendarIdKey);
      } else {
        await prefs.setString(_systemCalendarIdKey, calendarId);
      }
    } catch (_) {}
  }
}

final systemCalendarSyncPrefsProvider =
    NotifierProvider<SystemCalendarSyncPrefsNotifier, SystemCalendarSyncPrefs>(
      SystemCalendarSyncPrefsNotifier.new,
    );

class SystemCalendarSyncStatusNotifier
    extends Notifier<SystemCalendarSyncStatus> {
  @override
  SystemCalendarSyncStatus build() => const SystemCalendarSyncStatus();

  void set(SystemCalendarSyncStatus status) {
    state = status;
  }
}

final systemCalendarSyncStatusProvider =
    NotifierProvider<
      SystemCalendarSyncStatusNotifier,
      SystemCalendarSyncStatus
    >(SystemCalendarSyncStatusNotifier.new);

final systemCalendarSyncEngineProvider = Provider<SystemCalendarSyncEngine>((
  ref,
) {
  var disposed = false;
  ref.onDispose(() => disposed = true);
  final db = ref.watch(databaseProvider);
  final service = ref.watch(systemCalendarServiceProvider);
  return SystemCalendarSyncEngine(
    db: db,
    service: service,
    readConfig: () {
      final prefs = ref.read(systemCalendarSyncPrefsProvider);
      final locale =
          ref.read(localeProvider) ??
          WidgetsBinding.instance.platformDispatcher.locale;
      return SystemCalendarSyncConfig(
        enabled: prefs.enabled,
        mode: prefs.mode,
        calendarId: prefs.calendarId,
        todoPrefix: r9SystemCalendarTodoPrefix(locale),
        todoSourceLine: r9SystemCalendarTodoSourceLine(locale),
      );
    },
    onCalendarIdChanged: (calendarId) async {
      if (disposed) return;
      await ref
          .read(systemCalendarSyncPrefsProvider.notifier)
          .setCalendarId(calendarId);
    },
    onStatusChanged: (status) {
      if (disposed) return;
      ref.read(systemCalendarSyncStatusProvider.notifier).set(status);
    },
  );
});

/// Whether automatic system-calendar mirroring is disabled for the active
/// database.
///
/// Defaults to `true` for `AppDatabase.forTesting` databases so automated
/// tests never mirror rows into the host's real CalendarContract / EventKit
/// calendar unless explicitly overridden (for example with a fake service).
final systemCalendarMirrorDisabledProvider = Provider<bool>(
  (ref) => ref.watch(databaseProvider).isTesting,
);

/// Bumped whenever the system calendar contents or mappings may have changed,
/// so the read-only overlay re-reads the platform calendar.
final systemCalendarOverlayRevisionProvider = StateProvider<int>((ref) => 0);

class SystemCalendarSyncRuntime {
  SystemCalendarSyncRuntime(this._ref);

  final Ref _ref;
  Timer? _debounce;
  StreamSubscription<List<RecordChange>>? _subscription;
  StreamSubscription<SystemCalendarGateEvent>? _gateSubscription;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  SystemCalendarSyncGate get _gate =>
      SystemCalendarSyncGate.of(_ref.read(databaseProvider));

  bool get _mirrorDisabled => _ref.read(systemCalendarMirrorDisabledProvider);

  void start() {
    _gateSubscription = _gate.events.listen((event) {
      if (_disposed) return;
      switch (event) {
        case SystemCalendarGateEvent.paused:
          _debounce?.cancel();
          break;
        case SystemCalendarGateEvent.resumedDirty:
          _bumpRevision();
          requestSync(immediate: true);
          break;
        case SystemCalendarGateEvent.resumedClean:
          break;
      }
    });
    _subscription = _ref.read(recordBusProvider).changes.listen((batch) {
      if (_gate.isPaused) {
        if (_relevant(batch)) _gate.markDirty();
        return;
      }
      _bumpRevision();
      if (_relevant(batch)) requestSync();
    });
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_gate.isPaused) {
          _gate.markDirty();
          return;
        }
        _bumpRevision();
        _ref.invalidate(systemCalendarSnapshotProvider);
        requestSync(immediate: true);
      },
    );
    _ref.listen<SystemCalendarSyncPrefs>(systemCalendarSyncPrefsProvider, (
      previous,
      next,
    ) {
      if (!next.loaded) return;
      if (previous == null ||
          previous.enabled != next.enabled ||
          previous.mode != next.mode) {
        if (previous?.calendarId != next.calendarId) _bumpRevision();
        if (next.enabled) requestSync(immediate: true);
      } else if (previous.calendarId != next.calendarId) {
        _bumpRevision();
      }
    });
    _ref.listen<SystemCalendarSyncStatus>(systemCalendarSyncStatusProvider, (
      previous,
      next,
    ) {
      if (next.lastSyncedAt != null &&
          next.lastSyncedAt != previous?.lastSyncedAt) {
        _bumpRevision();
        _ref.invalidate(systemCalendarSnapshotProvider);
      }
    });
    final prefs = _ref.read(systemCalendarSyncPrefsProvider);
    if (prefs.loaded && prefs.enabled) {
      requestSync(immediate: true);
    }
  }

  bool _relevant(List<RecordChange> batch) {
    for (final change in batch) {
      if (change is RecordApplied) {
        if (change.type == RecordType.event ||
            change.type == RecordType.todo ||
            change.type == RecordType.taskAllocation) {
          return true;
        }
      } else if (change is RecordRemoved) {
        if (change.type == RecordType.event ||
            change.type == RecordType.todo) {
          return true;
        }
      } else if (change is TaskAllocationChanged) {
        return true;
      } else if (change is RecordsBulkChanged) {
        if (change.type == RecordType.event ||
            change.type == RecordType.todo) {
          return true;
        }
      }
    }
    return false;
  }

  void _bumpRevision() {
    if (_disposed) return;
    final notifier = _ref.read(systemCalendarOverlayRevisionProvider.notifier);
    notifier.state = notifier.state + 1;
  }

  void requestSync({bool immediate = false}) {
    if (_disposed) return;
    if (_mirrorDisabled) return;
    if (!_ref.read(systemCalendarSyncPrefsProvider).enabled) return;
    if (_gate.isPaused) {
      _debounce?.cancel();
      _gate.markDirty();
      return;
    }
    _debounce?.cancel();
    if (immediate) {
      unawaited(_runSync());
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_runSync());
    });
  }

  Future<void> _runSync() async {
    if (_disposed || _mirrorDisabled) return;
    if (_gate.isPaused) {
      _gate.markDirty();
      return;
    }
    try {
      await _ref.read(systemCalendarSyncEngineProvider).syncNow();
    } catch (_) {
      // The engine records failures in its status; nothing else to do here.
    } finally {
      _bumpRevision();
      if (!_disposed) _ref.invalidate(systemCalendarSnapshotProvider);
    }
  }

  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _subscription?.cancel();
    _gateSubscription?.cancel();
    _lifecycle?.dispose();
  }
}

final systemCalendarSyncRuntimeProvider = Provider<SystemCalendarSyncRuntime>((
  ref,
) {
  final runtime = SystemCalendarSyncRuntime(ref);
  runtime.start();
  ref.onDispose(runtime.dispose);
  return runtime;
});

class SystemCalendarOverlay {
  const SystemCalendarOverlay({
    required this.calendars,
    required this.events,
  });

  final List<ExternalCalendarInfo> calendars;
  final List<ExternalCalendarEvent> events;
}

final systemCalendarWriteAccessProvider =
    FutureProvider.autoDispose<SystemCalendarAccess>((ref) async {
      final service = ref.watch(systemCalendarServiceProvider);
      return service.checkWriteAccess();
    });

final systemCalendarCalendarsProvider =
    FutureProvider.autoDispose<List<ExternalCalendarInfo>>((ref) async {
      final service = ref.watch(systemCalendarServiceProvider);
      final access = await service.checkAccess();
      if (access != SystemCalendarAccess.granted) return const [];
      return service.listCalendars();
    });

/// Read-only system events for the calendar's visible range. Mapped events of
/// the dedicated DaySpark calendar are excluded so nothing renders twice.
final systemCalendarOverlayProvider =
    FutureProvider.autoDispose
        .family<SystemCalendarOverlay, ({DateTime start, DateTime end})>((
          ref,
          range,
        ) async {
          ref.watch(systemCalendarOverlayRevisionProvider);
          final service = ref.watch(systemCalendarServiceProvider);
          final disabled =
              ref.watch(systemCalendarEnabledProvider) ?? const <String>{};
          final access = await service.checkAccess();
          if (access != SystemCalendarAccess.granted) {
            return const SystemCalendarOverlay(calendars: [], events: []);
          }
          final calendars = await service.listCalendars();
          final events = await service.listEvents(range.start, range.end);
          final dedicatedId =
              ref.watch(systemCalendarSyncPrefsProvider).calendarId;
          var linked = const <String>{};
          if (dedicatedId != null) {
            final db = ref.watch(databaseProvider);
            final rows = await (db.select(db.systemCalendarLinks)
                  ..where((row) => row.systemCalendarId.equals(dedicatedId)))
                .get();
            linked = {for (final row in rows) row.systemEventId};
          }
          final visible = [
            for (final event in events)
              if (!disabled.contains(event.calendarId) &&
                  !(event.calendarId == dedicatedId &&
                      linked.contains(event.eventId)))
                event,
          ]..sort((a, b) => a.start.compareTo(b.start));
          return SystemCalendarOverlay(calendars: calendars, events: visible);
        });
