import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/providers/reminder_diagnostics_provider.dart';
import '../../../../domain/providers/shortcuts_provider.dart';
import '../../../../domain/records/reminder_reconciler.dart';
import '../../../../infrastructure/platform/notification_service.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// In-app reminder self-check: the planner snapshot, what the platform holds,
/// the permission and time zone, and the last reconcile report. The numbers
/// come from the same planner and gateway calls the reconciler uses.
class R9ReminderDiagnosticsPage extends ConsumerStatefulWidget {
  const R9ReminderDiagnosticsPage({super.key});

  @override
  ConsumerState<R9ReminderDiagnosticsPage> createState() =>
      _R9ReminderDiagnosticsPageState();
}

class _R9ReminderDiagnosticsPageState
    extends ConsumerState<R9ReminderDiagnosticsPage>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  void _refresh() {
    ref.invalidate(reminderChannelEnabledProvider);
    ref.invalidate(reminderDiagnosticsProvider);
    unawaited(
      NotificationService.refreshLocalTimeZone().then((_) {
        if (mounted) ref.invalidate(reminderDiagnosticsProvider);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    final async = ref.watch(reminderDiagnosticsProvider);
    final data = async.valueOrNull;

    return Scaffold(
      backgroundColor: ds.bg,
      body: Focus(
        autofocus: true,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (isImeComposingActive()) return KeyEventResult.ignored;
          final close =
              ref.read(shortcutBindingsProvider)[ShortcutAction.close]!;
          if (shortcutMatches(
            ShortcutAction.close,
            close,
            event,
            HardwareKeyboard.instance,
          )) {
            Navigator.of(context).maybePop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SafeArea(
        child: R9SettingsScroll(
          children: [
            Row(
              children: [
                R9IconButton(
                  key: const ValueKey('diagnostics:back'),
                  icon: Icons.arrow_back,
                  iconSize: 18,
                  tooltip: s.back,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: R9SettingsHeader(
                    title: s.diagnosticsTitle,
                    intro: s.diagnosticsIntro,
                  ),
                ),
              ],
            ),
            if (data == null)
              R9SettingsNote(async.hasError ? s.diagnosticsError : '…')
            else ...[
              if (!data.supported) R9SettingsNote(s.diagnosticsUnsupported),
              R9SettingsCard(
                key: const ValueKey('diagnostics:summary'),
                children: [
                  R9Field(
                    label: s.diagnosticsPermission,
                    value: _permissionLabel(data.permission, s),
                    mutedValue: true,
                    wrapValue: true,
                  ),
                  R9Field(
                    key: const ValueKey('diagnostics:delivery'),
                    label: s.diagnosticsDelivery,
                    value: _deliveryLabel(data.deliveryStatus, s),
                    valueColor: _deliveryColor(data.deliveryStatus, ds),
                    wrapValue: true,
                  ),
                  R9Field(
                    label: s.diagnosticsTimezone,
                    value: s.diagnosticsTimezoneValue(
                      data.timeZoneName,
                      _offset(data.timeZoneOffset),
                    ),
                    mutedValue: true,
                    wrapValue: true,
                  ),
                  R9Field(
                    label: s.diagnosticsPlanner,
                    value: data.supported
                        ? (data.nextFireAt == null
                              ? s.diagnosticsPlannerValueNone(data.plannedCount)
                              : s.diagnosticsPlannerValue(
                                  data.plannedCount,
                                  _formatDateTime(data.nextFireAt!),
                                ))
                        : '—',
                    mutedValue: true,
                    wrapValue: true,
                  ),
                  R9Field(
                    key: const ValueKey('diagnostics:horizon'),
                    label: s.diagnosticsHorizon,
                    value: data.supported
                        ? (data.horizonAt == null
                              ? '—'
                              : _formatDateTime(data.horizonAt!))
                        : '—',
                    mutedValue: true,
                    wrapValue: true,
                  ),
                  R9Field(
                    label: s.diagnosticsPending,
                    value: data.supported
                        ? s.diagnosticsPendingValue(
                            data.pendingCount,
                            data.snoozeCount,
                          )
                        : '—',
                    mutedValue: true,
                    wrapValue: true,
                  ),
                ],
              ),
              R9SectionHead(label: s.diagnosticsLastReconcile),
              R9SettingsCard(
                key: const ValueKey('diagnostics:last-reconcile'),
                children: [
                  if (data.lastReport == null)
                    R9Field(
                      label: s.diagnosticsLastReconcile,
                      value: s.diagnosticsLastNone,
                      mutedValue: true,
                      wrapValue: true,
                    )
                  else
                    R9Field(
                      label: s.diagnosticsLastReconcile,
                      value: s.diagnosticsLastValue(
                        _formatDateTime(data.lastReport!.at),
                        data.lastReport!.plannedCount,
                        data.lastReport!.pendingCount,
                        _modeLabel(data.lastReport!, s),
                      ),
                      mutedValue: true,
                      wrapValue: true,
                    ),
                ],
              ),
              if (data.lastError != null)
                R9SettingsNote(
                  s.diagnosticsLastError,
                  tone: R9SettingsNoteTone.danger,
                ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: R9Button(
                    key: const ValueKey('diagnostics:refresh'),
                    label: s.diagnosticsRefresh,
                    small: true,
                    onPressed: _refresh,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      ),
    );
  }

  String _permissionLabel(
    R9NotificationPermission permission,
    R9SettingsStrings s,
  ) => switch (permission) {
    R9NotificationPermission.granted => s.permissionGranted,
    R9NotificationPermission.notGranted => s.permissionNotGranted,
    R9NotificationPermission.systemManaged => s.permissionSystemManaged,
    R9NotificationPermission.unsupported => s.permissionUnsupported,
  };

  String _deliveryLabel(
    ReminderDeliveryStatus status,
    R9SettingsStrings s,
  ) => switch (status) {
    ReminderDeliveryStatus.deliverable => s.diagnosticsDeliveryOk,
    ReminderDeliveryStatus.degradedInexact => s.diagnosticsDeliveryInexact,
    ReminderDeliveryStatus.blockedPermission =>
      s.diagnosticsDeliveryBlockedPermission,
    ReminderDeliveryStatus.blockedChannel =>
      s.diagnosticsDeliveryBlockedChannel,
    ReminderDeliveryStatus.unsupported => s.diagnosticsDeliveryUnsupported,
  };

  Color _deliveryColor(ReminderDeliveryStatus status, DsColors ds) =>
      switch (status) {
        ReminderDeliveryStatus.deliverable => ds.ok,
        ReminderDeliveryStatus.degradedInexact => ds.warn,
        ReminderDeliveryStatus.blockedPermission ||
        ReminderDeliveryStatus.blockedChannel => ds.danger,
        ReminderDeliveryStatus.unsupported => ds.faint,
      };

  String _modeLabel(ReconcileReport report, R9SettingsStrings s) =>
      report.deliveryDenied
      ? s.diagnosticsModeDenied
      : (report.alarmsActive
            ? s.diagnosticsModeAlarm
            : s.diagnosticsModeNormal);
}

String _two(int value) => value.toString().padLeft(2, '0');

String _formatDateTime(DateTime value) =>
    '${value.year}-${_two(value.month)}-${_two(value.day)} '
    '${_two(value.hour)}:${_two(value.minute)}';

String _offset(Duration value) {
  final sign = value.isNegative ? '-' : '+';
  final minutes = value.inMinutes.abs();
  return '$sign${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
}
