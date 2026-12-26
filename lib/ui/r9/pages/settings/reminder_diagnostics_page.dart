import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/reminder_diagnostics_provider.dart';
import '../../../../domain/records/reminder_reconciler.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../../../infrastructure/platform/notification_gateway.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// In-app reminder self-check: the planner snapshot, what the platform holds,
/// the permission and time zone, and the last reconcile report. The numbers
/// come from the same planner and gateway calls the reconciler uses.
class R9ReminderDiagnosticsPage extends ConsumerWidget {
  const R9ReminderDiagnosticsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final s = context.r9s;
    final async = ref.watch(reminderDiagnosticsProvider);
    final data = async.valueOrNull;

    return Scaffold(
      backgroundColor: ds.bg,
      body: SafeArea(
        child: R9SettingsScroll(
          children: [
            Row(
              children: [
                R9IconButton(
                  key: const ValueKey('diagnostics:back'),
                  icon: Icons.arrow_back,
                  iconSize: 18,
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
                  ),
                  R9Field(
                    label: s.diagnosticsTimezone,
                    value: s.diagnosticsTimezoneValue(
                      data.timeZoneName,
                      _offset(data.timeZoneOffset),
                    ),
                    mutedValue: true,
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
                    onPressed: () =>
                        ref.invalidate(reminderDiagnosticsProvider),
                  ),
                ),
              ),
            ],
          ],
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
