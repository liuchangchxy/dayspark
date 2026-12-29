import 'package:alarm/alarm.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/utils/platform_target.dart';
import 'notification_service.dart';

/// One alarm the current desired set requires. Alarms are a delivery backend
/// over the same reminder plan as notifications — never a second truth.
final class AlarmRequest {
  const AlarmRequest({
    required this.id,
    required this.dateTime,
    required this.title,
    required this.body,
    this.stopButton = 'Stop',
  });

  final int id;
  final DateTime dateTime;
  final String title;
  final String body;
  final String stopButton;
}

/// What the plugin currently holds for DaySpark, for the settings page.
final class AlarmStatus {
  const AlarmStatus({required this.count, this.nextAt});

  static const AlarmStatus none = AlarmStatus(count: 0);

  final int count;
  final DateTime? nextAt;
}

/// The alarm-plugin surface DaySpark depends on. Swappable in tests so the
/// ordering rules (deferred init, background stopAll, restored-alarm reuse)
/// are observable without a platform.
abstract interface class AlarmBackend {
  Future<void> init();
  Future<List<AlarmSettings>> alarms();
  Future<bool> set(AlarmSettings settings);
  Future<bool> stop(int id);
  Future<void> stopAll();
}

final class PluginAlarmBackend implements AlarmBackend {
  const PluginAlarmBackend();

  @override
  Future<void> init() => Alarm.init();

  @override
  Future<List<AlarmSettings>> alarms() => Alarm.getAlarms();

  @override
  Future<bool> set(AlarmSettings settings) =>
      Alarm.set(alarmSettings: settings);

  @override
  Future<bool> stop(int id) => Alarm.stop(id);

  @override
  Future<void> stopAll() => Alarm.stopAll();
}

class AlarmService {
  static const _prefKey = 'system_alarm_enabled';

  @visibleForTesting
  static AlarmBackend backend = const PluginAlarmBackend();

  /// Host tests run on macOS, where [isNativeMobile] is false.
  @visibleForTesting
  static bool debugForceNative = false;

  static bool get _supported => isNativeMobile || debugForceNative;

  static bool get isSupported => _supported;

  /// Id used by the settings page's "test ringing" action. Kept apart from
  /// reminder ids so a test ring never overwrites a real scheduled reminder.
  static const int testAlarmId = 999999;

  static bool _initialized = false;
  static Future<void>? _initFuture;

  // Alarms the plugin currently owns. init() populates this from the restore
  // pass, so a cold-start reconcile can reuse restored alarms instead of
  // setting them a second time.
  static final Map<int, DateTime> _known = <int, DateTime>{};

  // stopAll takes 190-335 ms with 12 alarms. OFF must not wait for it, but a
  // subsequent ON must not race ahead of a still-running stopAll.
  static Future<void> _toggleTail = Future<void>.value();

  static Future<void> init() => _initFuture ??= _init();

  static Future<void> _init() async {
    if (!_supported) {
      _initialized = true;
      return;
    }
    try {
      await backend.init();
      _known.clear();
      for (final alarm in await backend.alarms()) {
        _known[alarm.id] = alarm.dateTime;
      }
      _initialized = true;
      // A previous session may have died between "preference = false" and the
      // native clear; never let the plugin's restore pass re-arm alarms the
      // user switched off.
      if (!await isEnabled()) {
        await backend.stopAll();
        _known.clear();
      }
    } catch (error) {
      // A failed init must not be final: leave no cached future so a later
      // schedule retries instead of dropping every alarm for the session.
      debugPrint('alarm: init failed: $error');
      _initFuture = null;
    }
  }

  static Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefKey) ?? false;
  }

  /// Persists the preference immediately. Turning alarms OFF clears the native
  /// copies on a background continuation so the switch never waits on
  /// [AlarmBackend.stopAll]; turning them ON waits out any pending clear so the
  /// caller's reconcile cannot be erased by a late stopAll.
  static Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, value);
    final previous = _toggleTail;
    final operation = previous.then((_) => _applyEnabled(value));
    _toggleTail = operation.catchError((Object error) {
      debugPrint('alarm: apply enabled=$value failed: $error');
    });
    if (value) {
      await _toggleTail;
    }
  }

  static Future<void> _applyEnabled(bool value) async {
    await init();
    if (!_initialized || value) return;
    await backend.stopAll();
    _known.clear();
  }

  static Future<bool> _defaultCanScheduleExactAlarms() async {
    if (!isAndroid) return true;
    return NotificationService().canScheduleExactAlarms();
  }

  @visibleForTesting
  static Future<bool> Function() canScheduleExactAlarms =
      _defaultCanScheduleExactAlarms;

  static Future<bool> _canScheduleExact() async {
    try {
      return await canScheduleExactAlarms();
    } catch (error) {
      debugPrint('alarm: exact alarm check failed: $error');
      return false;
    }
  }

  static Future<void> _clearManagedAlarms() async {
    // The transient test ring is independent of the reminder switch; a
    // foreground resume reconcile must not cut it short while it plays.
    final existing = await backend.alarms();
    final managed = existing
        .where((alarm) => alarm.id != testAlarmId)
        .toList();
    if (managed.isEmpty) return;
    if (managed.length == existing.length) {
      await backend.stopAll();
      _known.clear();
    } else {
      for (final alarm in managed) {
        await backend.stop(alarm.id);
        _known.remove(alarm.id);
      }
    }
  }

  static Future<void> scheduleAlarm({
    required int id,
    required String type,
    required DateTime dateTime,
    required String title,
    required String body,
    String stopButton = 'Stop',
  }) async {
    if (!_supported) return;
    if (dateTime.isBefore(DateTime.now())) return;
    await init();
    if (!_initialized) {
      debugPrint('alarm: schedule skipped before init: $id');
      return;
    }
    // A pending OFF wins over work that was queued before it.
    await _toggleTail;
    if (!await isEnabled()) return;
    if (!await _canScheduleExact()) return;

    final alarmId = type == 'event' ? id + 500000 : id + 600000;
    final known = _known[alarmId];
    if (known != null && known.isAtSameMomentAs(dateTime)) return;

    final alarmSettings = AlarmSettings(
      id: alarmId,
      dateTime: dateTime,
      assetAudioPath: null,
      loopAudio: true,
      vibrate: true,
      volumeSettings: VolumeSettings.fixed(),
      notificationSettings: NotificationSettings(
        title: title,
        body: body,
        stopButton: stopButton,
      ),
      warningNotificationOnKill: isIOS,
    );
    if (await backend.set(alarmSettings)) {
      _known[alarmId] = dateTime;
    }
  }

  /// Converges the plugin's alarms to [desired] by id.
  ///
  /// Returns true when alarms currently own reminder delivery (the switch is
  /// on and the plugin accepted the schedule). The reconciler uses that answer
  /// to keep ordinary notifications from firing a second time for the same
  /// reminder.
  ///
  /// This is the only scheduling path used by the reconciler. It also clears
  /// alarms created by the previous `+500000/+600000` id scheme: they are not
  /// in the desired set, so they become extras and are stopped.
  static Future<bool> reconcile(
    List<AlarmRequest> desired, {
    bool? exactAlarmAllowed,
  }) async {
    if (!_supported) return false;
    await init();
    if (!_initialized) return false;
    var active = false;
    final operation = _toggleTail.then((_) async {
      active = await _applyReconcile(
        desired,
        exactAlarmAllowed: exactAlarmAllowed,
      );
    });
    _toggleTail = operation.catchError((Object error) {
      debugPrint('alarm: reconcile failed: $error');
    });
    await _toggleTail;
    return active;
  }

  static Future<bool> _applyReconcile(
    List<AlarmRequest> desired, {
    bool? exactAlarmAllowed,
  }) async {
    if (!_initialized) return false;
    if (!await isEnabled()) {
      await _clearManagedAlarms();
      return false;
    }
    // alarm 5.2.1 hardcodes setExactAndAllowWhileIdle and swallows
    // SecurityException while still saving into AlarmStorage and returning
    // success. Refuse to schedule and clear stale managed entries whenever
    // exact alarms are unavailable so ordinary notifications take over.
    final canExact = (exactAlarmAllowed ?? true) && await _canScheduleExact();
    if (!canExact) {
      await _clearManagedAlarms();
      return false;
    }

    final now = DateTime.now();
    final desiredById = <int, AlarmRequest>{
      for (final request in desired)
        if (request.dateTime.isAfter(now)) request.id: request,
    };
    final existing = <int, AlarmSettings>{
      for (final alarm in await backend.alarms()) alarm.id: alarm,
    };

    for (final alarm in existing.values) {
      if (desiredById.containsKey(alarm.id) || alarm.id == testAlarmId) {
        continue;
      }
      await backend.stop(alarm.id);
      _known.remove(alarm.id);
    }

    var allAccepted = true;
    for (final request in desiredById.values) {
      final current = existing[request.id];
      if (current != null &&
          current.dateTime.isAtSameMomentAs(request.dateTime) &&
          current.notificationSettings.title == request.title &&
          current.notificationSettings.body == request.body &&
          current.notificationSettings.stopButton == request.stopButton) {
        _known[request.id] = request.dateTime;
        continue;
      }
      final settings = AlarmSettings(
        id: request.id,
        dateTime: request.dateTime,
        assetAudioPath: null,
        loopAudio: true,
        vibrate: true,
        volumeSettings: VolumeSettings.fixed(),
        notificationSettings: NotificationSettings(
          title: request.title,
          body: request.body,
          stopButton: request.stopButton,
        ),
        warningNotificationOnKill: isIOS,
      );
      if (await backend.set(settings)) {
        _known[request.id] = request.dateTime;
      } else {
        allAccepted = false;
        break;
      }
    }
    if (!allAccepted) {
      await _clearManagedAlarms();
    }
    return allAccepted;
  }

  /// Future alarms currently owned by the plugin, excluding the transient
  /// test-ring slot. Used by the settings page to show whether the switch
  /// actually has anything to ring and when the next one fires.
  static Future<AlarmStatus> status() async {
    if (!_supported) return AlarmStatus.none;
    if (!await _canScheduleExact()) return AlarmStatus.none;
    await init();
    if (!_initialized) return AlarmStatus.none;
    try {
      final now = DateTime.now();
      final upcoming =
          (await backend.alarms())
              .where(
                (alarm) =>
                    alarm.id != testAlarmId && alarm.dateTime.isAfter(now),
              )
              .toList()
            ..sort((a, b) => a.dateTime.compareTo(b.dateTime));
      if (upcoming.isEmpty) return AlarmStatus.none;
      return AlarmStatus(
        count: upcoming.length,
        nextAt: upcoming.first.dateTime,
      );
    } catch (error) {
      debugPrint('alarm: status failed: $error');
      return AlarmStatus.none;
    }
  }

  /// Schedules one short alarm so the user can verify ringing on the real
  /// device. Independent of the reminder switch: it rings once and does not
  /// change the preference.
  static Future<bool> testRing({
    required String title,
    required String body,
    String stopButton = 'Stop',
    DateTime? at,
  }) async {
    if (!_supported) return false;
    if (!await _canScheduleExact()) return false;
    await init();
    if (!_initialized) return false;
    final when = at ?? DateTime.now().add(const Duration(seconds: 3));
    final settings = AlarmSettings(
      id: testAlarmId,
      dateTime: when,
      assetAudioPath: null,
      loopAudio: true,
      vibrate: true,
      volumeSettings: VolumeSettings.fixed(),
      notificationSettings: NotificationSettings(
        title: title,
        body: body,
        stopButton: stopButton,
      ),
      warningNotificationOnKill: isIOS,
    );
    try {
      return await backend.set(settings);
    } catch (error) {
      debugPrint('alarm: test ring failed: $error');
      return false;
    }
  }

  @visibleForTesting
  static String get debugPrefKey => _prefKey;

  @visibleForTesting
  static Future<void> debugSettled() => _toggleTail;

  @visibleForTesting
  static void debugReset() {
    backend = const PluginAlarmBackend();
    debugForceNative = false;
    canScheduleExactAlarms = _defaultCanScheduleExactAlarms;
    _initialized = false;
    _initFuture = null;
    _known.clear();
    _toggleTail = Future<void>.value();
  }
}
