import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/alarm_provider.dart';
import '../../../../infrastructure/platform/alarm_service.dart';
import '../../../../infrastructure/platform/notification_service.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Android 12+ exact-alarm gate. A fallback row only appears when it is off;
/// the manifest normally grants it up front.
final r9CanScheduleExactProvider = FutureProvider.autoDispose<bool>(
  (ref) => NotificationService().canScheduleExactAlarms(),
);

/// The real system authorization, re-read on resume so a change made in
/// System Settings is reflected when the user comes back.
final r9NotificationPermissionProvider =
    FutureProvider.autoDispose<R9NotificationPermission>(
      (ref) => NotificationService().notificationPermission(),
    );

/// Settings · 通知与响铃. Only the capability the platform actually exposes:
/// the reminder-ringing switch on Android/iOS, the permission prompt on every
/// platform with a runtime prompt, the exact-alarm gate on Android, and the
/// live scheduled/next-ring status so the switch never silently does nothing.
class R9NotificationSettings extends ConsumerStatefulWidget {
  const R9NotificationSettings({super.key});

  @override
  ConsumerState<R9NotificationSettings> createState() =>
      _R9NotificationSettingsState();
}

class _R9NotificationSettingsState extends ConsumerState<R9NotificationSettings>
    with WidgetsBindingObserver {
  bool? _alarm;
  AlarmStatus _status = AlarmStatus.none;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() async {
      final enabled = await AlarmService.isEnabled();
      final status = enabled ? await AlarmService.status() : AlarmStatus.none;
      if (mounted && _alarm == null) {
        setState(() {
          _alarm = enabled;
          _status = status;
        });
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user may have changed the permission in System Settings while the
    // app was in the background; the page must not keep showing the old answer.
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(r9NotificationPermissionProvider);
      ref.invalidate(r9CanScheduleExactProvider);
      _refreshAlarmStatus();
    }
  }

  Future<void> _refreshAlarmStatus() async {
    final enabled = _alarm ?? await AlarmService.isEnabled();
    final status = enabled ? await AlarmService.status() : AlarmStatus.none;
    if (!mounted) return;
    setState(() {
      _alarm = enabled;
      _status = status;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final platform = defaultTargetPlatform;
    // The platform's real ability to deliver, not a generic "not web" test.
    // Linux and Web cannot schedule at all, and the page must not promise
    // otherwise; Windows schedules through the WinRT toast backend.
    final available = NotificationService().supportsScheduling;
    final showsAlarm =
        available &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    final showsApplePermission =
        available &&
        (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);
    final permission = ref.watch(r9NotificationPermissionProvider).valueOrNull;
    final showsAndroidPermission =
        showsAlarm &&
        platform == TargetPlatform.android &&
        permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged;
    final showsExactAlarm = available && platform == TargetPlatform.android;
    final permissionLabel = switch (permission) {
      R9NotificationPermission.granted => s.permissionGranted,
      R9NotificationPermission.notGranted => s.permissionNotGranted,
      R9NotificationPermission.systemManaged => s.permissionSystemManaged,
      R9NotificationPermission.unsupported => s.permissionUnsupported,
      null => s.permissionNotAsked,
    };

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(
          title: s.notificationsTitle,
          intro: s.notificationsIntro,
        ),
        R9SectionHead(label: s.platformCapability),
        R9SettingsCard(
          children: [
            R9Field(
              label: s.platformCapability,
              value: available
                  ? s.notificationsAvailable
                  : s.notificationsUnsupported,
              mutedValue: true,
            ),
            R9Field(
              label: s.permissionLabel,
              value: permissionLabel,
              mutedValue: true,
            ),
          ],
        ),
        if (showsApplePermission || showsAndroidPermission)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: R9Button(
                key: const ValueKey('settings:request-notification-permission'),
                label: s.requestPermission,
                onPressed: _requestPermission,
              ),
            ),
          ),
        // `settings.js notify()` has two sections: the platform capability and
        // the reminder note. The ringing switch only exists where the platform
        // can actually ring; elsewhere the section would be a heading over
        // a single truncated sentence, so it folds into the note below.
        if (showsAlarm) ...[
          R9SectionHead(label: s.systemAlarm),
          R9SettingsCard(
            children: [
              R9SettingsToggleRow(
                key: const ValueKey('settings:reminder-ringing'),
                label: s.systemAlarm,
                description: s.systemAlarmDesc,
                value: _alarm ?? false,
                divider: true,
                onChanged: _busy ? null : _toggleAlarm,
              ),
              if (_alarm == true) _statusRow(context, _status),
              if (showsExactAlarm) _exactAlarmRow(context),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: R9Button(
                key: const ValueKey('settings:test-ring'),
                label: s.alarmTestRing,
                small: true,
                onPressed: _testRing,
              ),
            ),
          ),
          if (permission == R9NotificationPermission.notGranted)
            R9SettingsNote(
              s.alarmPermissionBlocked,
              tone: R9SettingsNoteTone.danger,
            ),
        ],
        R9SectionHead(label: s.remindersSection),
        R9SettingsNote(s.remindersNote),
        if (!showsAlarm) R9SettingsNote(s.notificationsPlatformDefault),
        R9SettingsNote(s.notificationsPermissionNote),
      ],
    );
  }

  Widget _statusRow(BuildContext context, AlarmStatus status) {
    final s = context.r9s;
    final ds = context.r9;
    final next = status.nextAt;
    final text = next == null
        ? s.alarmNoneScheduled
        : s.alarmScheduled(status.count, _formatDateTime(next));
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.lineSoft)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.alarmStatusLabel,
            style: R9Type.meta.copyWith(color: ds.muted),
          ),
          const SizedBox(height: 4),
          Text(
            text,
            style: R9Type.fieldValue.copyWith(
              color: next == null ? ds.warn : ds.ink,
            ),
          ),
        ],
      ),
    );
  }

  Widget _exactAlarmRow(BuildContext context) {
    final s = context.r9s;
    final canExact = ref.watch(r9CanScheduleExactProvider).valueOrNull;
    if (canExact != false) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              s.exactAlarmDesc,
              style: R9Type.meta.copyWith(color: context.r9.muted),
            ),
          ),
          const SizedBox(width: 10),
          R9Button(
            label: s.exactAlarmTitle,
            small: true,
            onPressed: () async {
              await NotificationService().requestExactAlarmsPermission();
              ref.invalidate(r9CanScheduleExactProvider);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _requestPermission() async {
    final s = context.r9s;
    await NotificationService().requestPermission();
    if (!mounted) return;
    // Re-read the system answer instead of assuming the prompt said yes.
    ref.invalidate(r9NotificationPermissionProvider);
    r9Toast(context, s.permissionAsked);
  }

  /// Checks the delivery preconditions before turning ringing on or testing
  /// it. A denied prompt or an unavailable exact-alarm gate must be visible
  /// and actionable instead of enabling a switch that can never ring.
  Future<bool> _ensureAlarmPermissions() async {
    final s = context.r9s;
    final service = NotificationService();
    var permission = await service.notificationPermission();
    if (permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged) {
      await service.requestPermission();
      permission = await service.notificationPermission();
      if (!mounted) return false;
      ref.invalidate(r9NotificationPermissionProvider);
    }
    if (permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged) {
      if (mounted) r9Toast(context, s.alarmNeedNotificationPermission);
      return false;
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      if (!await service.canScheduleExactAlarms()) {
        await service.requestExactAlarmsPermission();
        final canExact = await service.canScheduleExactAlarms();
        if (!mounted) return false;
        ref.invalidate(r9CanScheduleExactProvider);
        if (!canExact) {
          r9Toast(context, s.alarmNeedExactPermission);
          return false;
        }
      }
    }
    return true;
  }

  Future<void> _toggleAlarm(bool enabled) async {
    final s = context.r9s;
    if (_busy) return;
    if (enabled) {
      final allowed = await _ensureAlarmPermissions();
      if (!allowed || !mounted) return;
    }
    final previous = _alarm ?? false;
    setState(() {
      _busy = true;
      _alarm = enabled;
      if (!enabled) _status = AlarmStatus.none;
    });
    try {
      await ref.read(alarmToggleProvider)(enabled);
      await _refreshAlarmStatus();
    } catch (error) {
      debugPrint('settings: alarm toggle failed: $error');
      if (!mounted) return;
      setState(() => _alarm = previous);
      r9Toast(context, s.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _testRing() async {
    final s = context.r9s;
    if (!AlarmService.isSupported) {
      r9Toast(context, s.alarmTestRingUnsupported);
      return;
    }
    final allowed = await _ensureAlarmPermissions();
    if (!allowed || !mounted) return;
    final ok = await AlarmService.testRing(
      title: s.alarmTestRingTitle,
      body: s.alarmTestRingBody,
      stopButton: s.alarmStopButton,
    );
    if (!mounted) return;
    r9Toast(context, ok ? s.alarmTestRingScheduled : s.alarmTestRingFailed);
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

String _formatDateTime(DateTime value) =>
    '${value.year}-${_two(value.month)}-${_two(value.day)} '
    '${_two(value.hour)}:${_two(value.minute)}';
