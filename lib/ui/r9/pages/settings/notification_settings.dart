import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../domain/providers/alarm_provider.dart';
import '../../../../domain/providers/reminders_provider.dart';
import '../../../../infrastructure/platform/alarm_service.dart';
import '../../../../infrastructure/platform/app_settings_opener.dart';
import '../../../../infrastructure/platform/notification_gateway.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'reminder_diagnostics_page.dart';
import 'settings_common.dart';

/// Whether the user has already seen the explanation shown before the first
/// system notification prompt. The prompt is never shown without it.
const kNotificationRationaleSeenPrefKey = 'r9_notification_rationale_seen';

/// Android 12+ exact-alarm gate. A fallback row only appears when it is off;
/// the manifest normally grants it up front.
final r9CanScheduleExactProvider = FutureProvider.autoDispose<bool>(
  (ref) => ref.watch(notificationServiceProvider).canScheduleExactAlarms(),
);

/// The real system authorization, re-read on resume so a change made in
/// System Settings is reflected when the user comes back.
final r9NotificationPermissionProvider =
    FutureProvider.autoDispose<R9NotificationPermission>(
      (ref) => ref.watch(notificationServiceProvider).notificationPermission(),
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
      ref.invalidate(reminderSummaryProvider);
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
    final available = ref.watch(notificationServiceProvider).supportsScheduling;
    final showsAlarm =
        available &&
        (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
    final showsApplePermission =
        available &&
        (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);
    final permissionAsync = ref.watch(r9NotificationPermissionProvider);
    final permission = permissionAsync.valueOrNull;
    // The request button only appears for a known, not-yet-granted state:
    // while the permission is loading it stays hidden, and Apple platforms
    // report `granted` once authorized so the button disappears there too.
    final showsAppleRequest =
        showsApplePermission &&
        permission != null &&
        permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged;
    final showsAndroidRequest =
        showsAlarm &&
        platform == TargetPlatform.android &&
        permission != null &&
        permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged;
    final showsRequestButton = showsAppleRequest || showsAndroidRequest;
    final showsExactAlarm = available && platform == TargetPlatform.android;
    final canExact = showsExactAlarm
        ? ref.watch(r9CanScheduleExactProvider).valueOrNull
        : null;
    final exactBlocked = showsExactAlarm && canExact == false;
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
              wrapValue: true,
            ),
            R9Field(
              label: s.permissionLabel,
              value: permissionLabel,
              mutedValue: true,
              wrapValue: true,
            ),
          ],
        ),
        if (showsRequestButton)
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
        if ((showsApplePermission || showsAlarm) &&
            permission == R9NotificationPermission.notGranted) ...[
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: R9SettingsNote(
              s.permissionDeniedGuide,
              tone: R9SettingsNoteTone.danger,
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: R9Button(
                key: const ValueKey('settings:open-system-settings'),
                label: s.openSystemSettings,
                small: true,
                onPressed: _openSystemSettings,
              ),
            ),
          ),
        ],
        R9SectionHead(label: s.nextRingSection),
        _nextRingCard(context, available: available),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              key: const ValueKey('settings:reminder-diagnostics'),
              label: s.reminderDiagnostics,
              small: true,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const R9ReminderDiagnosticsPage(),
                ),
              ),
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
              if (_alarm == true)
                _statusRow(context, _status, exactBlocked: exactBlocked),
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

  Widget _nextRingCard(BuildContext context, {required bool available}) {
    final s = context.r9s;
    final ds = context.r9;
    final summary = ref.watch(reminderSummaryProvider);
    final Widget content;
    if (!available) {
      content = R9Field(
        label: s.nextRingLabel,
        value: s.nextRingUnsupported,
        mutedValue: true,
        wrapValue: true,
      );
    } else if (summary.hasError) {
      content = Padding(
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 12),
        child: Text(
          s.nextRingError,
          style: R9Type.fieldValue.copyWith(color: ds.danger),
        ),
      );
    } else if (summary.isLoading && !summary.hasValue) {
      // Loading is not "nothing scheduled": read the schedule before saying so.
      content = R9Field(
        key: const ValueKey('settings:next-ring-loading'),
        label: s.nextRingLabel,
        value: s.nextRingLoading,
        mutedValue: true,
        wrapValue: true,
      );
    } else if (summary.valueOrNull == null) {
      content = R9Field(
        label: s.nextRingLabel,
        value: s.nextRingNone,
        mutedValue: true,
        wrapValue: true,
      );
    } else {
      final next = summary.valueOrNull!;
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          R9Field(
            label: s.nextRingLabel,
            value: s.nextRingSummary(_formatDateTime(next.nextAt), next.count),
            mutedValue: true,
            wrapValue: true,
          ),
          // §43: how far ahead the current plan reaches. A daily series is
          // capped at 16 slots, so this tells the user when the schedule runs
          // out without opening diagnostics.
          R9Field(
            key: const ValueKey('settings:next-ring-horizon'),
            label: s.nextRingHorizonLabel,
            value: _formatDateTime(next.lastAt),
            mutedValue: true,
            wrapValue: true,
          ),
        ],
      );
    }
    return R9SettingsCard(
      key: const ValueKey('settings:next-ring'),
      children: [content],
    );
  }

  Widget _statusRow(
    BuildContext context,
    AlarmStatus status, {
    required bool exactBlocked,
  }) {
    final s = context.r9s;
    final ds = context.r9;
    final next = status.nextAt;
    final text = exactBlocked
        ? s.alarmNeedExactPermission
        : next == null
        ? s.alarmNoneScheduled
        : s.alarmScheduled(status.count, _formatDateTime(next));
    final warn = exactBlocked || next == null;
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
            style: R9Type.fieldValue.copyWith(color: warn ? ds.warn : ds.ink),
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
              await ref
                  .read(notificationServiceProvider)
                  .requestExactAlarmsPermission();
              ref.invalidate(r9CanScheduleExactProvider);
            },
          ),
        ],
      ),
    );
  }

  /// Shows the explanation before the first system prompt. Returns true when
  /// the user agreed to continue; later prompts skip straight through.
  Future<bool> _confirmRationale() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(kNotificationRationaleSeenPrefKey) ?? false) return true;
    if (!mounted) return false;
    final agreed = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      builder: (ctx) {
        final ds = ctx.r9;
        final strings = ctx.r9s;
        return Dialog(
          key: const ValueKey('notification-rationale:dialog'),
          backgroundColor: ds.surface,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ds.r(R9Size.r6)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: ds.primarySoft,
                      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                    ),
                    child: Icon(
                      Icons.notifications_active_outlined,
                      color: ds.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    strings.permissionRationaleTitle,
                    style: R9Type.sectionTitle.copyWith(color: ds.ink),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.permissionRationaleBody,
                    style: R9Type.body.copyWith(
                      fontSize: 13,
                      color: ds.ink2,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      R9Button(
                        key: const ValueKey('notification-rationale:cancel'),
                        label: strings.cancel,
                        variant: R9ButtonVariant.ghost,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                      const SizedBox(width: 8),
                      R9Button(
                        key: const ValueKey('notification-rationale:allow'),
                        label: strings.permissionRationaleAllow,
                        variant: R9ButtonVariant.primary,
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (agreed == true) {
      await prefs.setBool(kNotificationRationaleSeenPrefKey, true);
      return true;
    }
    return false;
  }

  Future<void> _requestPermission() async {
    final s = context.r9s;
    if (!await _confirmRationale() || !mounted) return;
    await ref.read(notificationServiceProvider).requestPermission();
    if (!mounted) return;
    // Re-read the system answer instead of assuming the prompt said yes.
    ref.invalidate(r9NotificationPermissionProvider);
    r9Toast(context, s.permissionAsked);
  }

  Future<void> _openSystemSettings() async {
    final s = context.r9s;
    final opened = await ref
        .read(appSettingsOpenerProvider)
        .openNotificationSettings();
    if (!opened && mounted) r9Toast(context, s.openSystemSettingsUnsupported);
  }

  /// Checks the delivery preconditions before turning ringing on or testing
  /// it. A denied prompt or an unavailable exact-alarm gate must be visible
  /// and actionable instead of enabling a switch that can never ring.
  Future<bool> _ensureAlarmPermissions() async {
    final s = context.r9s;
    final service = ref.read(notificationServiceProvider);
    var permission = await service.notificationPermission();
    if (permission != R9NotificationPermission.granted &&
        permission != R9NotificationPermission.systemManaged) {
      if (!await _confirmRationale() || !mounted) {
        if (mounted) r9Toast(context, s.alarmNeedNotificationPermission);
        return false;
      }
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
      if (mounted) ref.invalidate(reminderSummaryProvider);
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
