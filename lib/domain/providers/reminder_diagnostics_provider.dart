import 'dart:math' as math;

import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/record_bus_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/reminder_planner.dart';
import 'package:dayspark/domain/records/reminder_reconciler.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether planned reminders can actually reach the user on this device.
enum ReminderDeliveryStatus {
  deliverable,
  degradedInexact,
  blockedPermission,
  blockedChannel,
  unsupported,
}

/// Optional override hook for Android notification channel status so tests and
/// non-plugin gateways do not have to expand [NotificationGateway].
final reminderChannelEnabledProvider = FutureProvider.autoDispose<bool?>((
  ref,
) async {
  final gateway = ref.watch(notificationServiceProvider);
  if (gateway is NotificationService) {
    return gateway.isReminderChannelEnabled();
  }
  return null;
});

/// A snapshot of what the reminder pipeline plans, what the OS holds, and what
/// the last reconcile run saw. Built from the same [ReminderPlanner.plan] call
/// and the same gateway methods the reconciler uses.
final class ReminderDiagnostics {
  const ReminderDiagnostics({
    required this.supported,
    required this.permission,
    required this.deliveryDenied,
    required this.canScheduleExact,
    required this.channelEnabled,
    required this.deliveryStatus,
    required this.budget,
    required this.plannedCount,
    required this.pendingCount,
    required this.snoozeCount,
    required this.nextFireAt,
    required this.horizonAt,
    required this.timeZoneName,
    required this.timeZoneOffset,
    required this.lastReport,
    required this.reconcileRuns,
    required this.lastError,
  });

  final bool supported;
  final R9NotificationPermission permission;
  final bool deliveryDenied;
  final bool canScheduleExact;
  final bool? channelEnabled;
  final ReminderDeliveryStatus deliveryStatus;
  final int budget;
  final int plannedCount;
  final int pendingCount;
  final int snoozeCount;
  final DateTime? nextFireAt;

  /// Latest fire time in the planned set plus snoozes: how far ahead the
  /// current schedule reaches (R9.1 §43).
  final DateTime? horizonAt;
  final String timeZoneName;
  final Duration timeZoneOffset;
  final ReconcileReport? lastReport;
  final int reconcileRuns;
  final Object? lastError;
}

ReminderDeliveryStatus _resolveDeliveryStatus({
  required bool supported,
  required R9NotificationPermission permission,
  required bool? channelEnabled,
  required bool canScheduleExact,
}) {
  if (!supported) return ReminderDeliveryStatus.unsupported;
  if (permission == R9NotificationPermission.notGranted) {
    return ReminderDeliveryStatus.blockedPermission;
  }
  if (channelEnabled == false) {
    return ReminderDeliveryStatus.blockedChannel;
  }
  if (!canScheduleExact) {
    return ReminderDeliveryStatus.degradedInexact;
  }
  return ReminderDeliveryStatus.deliverable;
}

final reminderDiagnosticsProvider =
    FutureProvider.autoDispose<ReminderDiagnostics>((ref) async {
      final gateway = ref.watch(notificationServiceProvider);
      final now = DateTime.now();
      final timeZoneName = now.timeZoneName;
      final timeZoneOffset = now.timeZoneOffset;
      final reconciler = ref.read(reminderReconcilerProvider);
      final permission = await gateway.notificationPermission();
      if (!gateway.supportsScheduling) {
        return ReminderDiagnostics(
          supported: false,
          permission: permission,
          deliveryDenied: permission == R9NotificationPermission.notGranted,
          canScheduleExact: false,
          channelEnabled: null,
          deliveryStatus: ReminderDeliveryStatus.unsupported,
          budget: 0,
          plannedCount: 0,
          pendingCount: 0,
          snoozeCount: 0,
          nextFireAt: null,
          horizonAt: null,
          timeZoneName: timeZoneName,
          timeZoneOffset: timeZoneOffset,
          lastReport: reconciler.lastReport,
          reconcileRuns: reconciler.reconcileRuns,
          lastError: reconciler.lastError,
        );
      }
      final canScheduleExact = await gateway.canScheduleExactAlarms();
      final channelEnabled = await ref.watch(
        reminderChannelEnabledProvider.future,
      );
      final db = ref.watch(databaseProvider);
      final todos = await db.select(db.todos).get();
      final events = await db.select(db.events).get();
      final reminders = await db.select(db.reminders).get();
      final instanceStates = await db.select(db.taskInstanceStates).get();
      var pending = const <PendingNotification>[];
      try {
        pending = await gateway.pendingNotifications();
      } catch (_) {
        // A failed read tells the user nothing about pending entries; the
        // planner snapshot below is still accurate.
      }
      final snoozeFireAts = <DateTime>[
        for (final row in pending)
          if (row.payload?.kind == NotificationKind.snooze &&
              row.payload?.fireAt != null &&
              row.payload!.fireAt!.isAfter(now))
            row.payload!.fireAt!,
      ];
      final budget = gateway.notificationBudget;
      final deliveryDenied = permission == R9NotificationPermission.notGranted;
      final deliveryStatus = _resolveDeliveryStatus(
        supported: true,
        permission: permission,
        channelEnabled: channelEnabled,
        canScheduleExact: canScheduleExact,
      );
      final seriesBudget = deliveryDenied
          ? budget
          : math.max(0, budget - snoozeFireAts.length);
      final plan = ReminderPlanner.plan(
        todos: todos,
        events: events,
        reminders: reminders,
        instanceStates: instanceStates,
        now: now,
        budget: seriesBudget,
        strings: const ReminderStrings(
          eventTitle: '',
          todoTitle: '',
          eventBody: '',
          todoBody: '',
        ),
      );
      DateTime? next;
      DateTime? horizon;
      void consider(DateTime at) {
        if (next == null || at.isBefore(next!)) next = at;
        if (horizon == null || at.isAfter(horizon!)) horizon = at;
      }

      for (final n in plan.desired) {
        consider(n.fireAt);
      }
      for (final at in snoozeFireAts) {
        consider(at);
      }
      return ReminderDiagnostics(
        supported: true,
        permission: permission,
        deliveryDenied: deliveryDenied,
        canScheduleExact: canScheduleExact,
        channelEnabled: channelEnabled,
        deliveryStatus: deliveryStatus,
        budget: budget,
        plannedCount: plan.desired.length,
        pendingCount: pending.length,
        snoozeCount: snoozeFireAts.length,
        nextFireAt: next,
        horizonAt: horizon,
        timeZoneName: timeZoneName,
        timeZoneOffset: timeZoneOffset,
        lastReport: reconciler.lastReport,
        reconcileRuns: reconciler.reconcileRuns,
        lastError: reconciler.lastError,
      );
    });
