import 'dart:math' as math;

import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/record_bus_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/reminder_planner.dart';
import 'package:dayspark/domain/records/reminder_reconciler.dart';
import 'package:dayspark/infrastructure/platform/notification_gateway.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A snapshot of what the reminder pipeline plans, what the OS holds, and what
/// the last reconcile run saw. Built from the same [ReminderPlanner.plan] call
/// and the same gateway methods the reconciler uses.
final class ReminderDiagnostics {
  const ReminderDiagnostics({
    required this.supported,
    required this.permission,
    required this.deliveryDenied,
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
