import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import 'package:dayspark/core/security/notification_masking.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/record_change.dart';
import 'package:dayspark/domain/records/reminder_planner.dart';
import 'package:dayspark/infrastructure/platform/alarm_service.dart';
import 'package:dayspark/infrastructure/platform/notification_gateway.dart';

/// What the most recent reconcile run saw and decided. The reminder
/// diagnostics page reads this so it can show the same facts the reconciler
/// acted on instead of a private guess.
final class ReconcileReport {
  const ReconcileReport({
    required this.at,
    required this.supported,
    required this.masked,
    required this.deliveryDenied,
    required this.alarmsActive,
    required this.plannedCount,
    required this.pendingCount,
    required this.validSnoozeCount,
    this.horizonAt,
  });

  final DateTime at;
  final bool supported;
  final bool masked;
  final bool deliveryDenied;
  final bool alarmsActive;
  final int plannedCount;
  final int pendingCount;
  final int validSnoozeCount;

  /// Latest fire time in the plan this run reconciled (R9.1 §43).
  final DateTime? horizonAt;
}

/// Reconciles database facts with the notifications the OS actually holds.
///
/// There is deliberately no in-process advance timer and no in-memory
/// "already scheduled" ledger. Correctness comes from recomputing the desired
/// set from a database snapshot and diffing it against
/// [NotificationGateway.pendingNotifications] after every relevant event
/// (startup, resume, write batch, locale/alarm change, notification action).
/// A crash between two platform calls simply leaves the next run to converge.
final class ReminderReconciler {
  ReminderReconciler({
    required AppDatabase db,
    required NotificationGateway notifications,
    DateTime Function()? clock,
    int? budget,
    Future<bool> Function()? lockActive,
  }) : _db = db,
       _notifications = notifications,
       _clock = clock ?? DateTime.now,
       _budget = budget,
       _lockActive = lockActive ?? const NotificationMasking().isActive;

  final AppDatabase _db;
  final NotificationGateway _notifications;
  final DateTime Function() _clock;
  final Future<bool> Function() _lockActive;

  /// Global notification capacity. Null means "ask the delivery backend" —
  /// capacity belongs to the backend, not to the process host.
  final int? _budget;

  /// All triggers share one serial queue: a batch, a locale change and a
  /// resume can never diff the same snapshot concurrently. A failure in one
  /// action must not block the queue forever.
  Future<void> _tail = Future<void>.value();

  ReconcileReport? _lastReport;
  int _reconcileRuns = 0;
  Object? _lastError;

  /// The most recent completed run, or null before the first run completes.
  ReconcileReport? get lastReport => _lastReport;

  /// How many reconcile runs have completed in this process.
  int get reconcileRuns => _reconcileRuns;

  /// The most recent error a run ended with, if any.
  Object? get lastError => _lastError;

  Future<void> handle(List<RecordChange> batch) => _enqueue(_reconcile);

  Future<void> reconcileAll() => _enqueue(_reconcile);

  Future<void> onLocaleChanged() => _enqueue(_reconcile);

  Future<void> onAlarmEnabled() => _enqueue(_reconcile);

  Future<void> onAppResumed() => _enqueue(_reconcile);

  Future<void> _enqueue(Future<void> Function() action) {
    final guarded = _tail.then((_) => action()).catchError((Object e) {
      debugPrint('reminder_reconciler: $e');
      _lastError = e;
    });
    _tail = guarded;
    return guarded;
  }

  Future<void> _reconcile() async {
    if (!_notifications.supportsScheduling) {
      // Linux and Web cannot deliver a local notification. Schedule nothing
      // and claim nothing.
      _record(
        masked: false,
        deliveryDenied: false,
        alarmsActive: false,
        plannedCount: 0,
        pendingCount: 0,
        validSnoozeCount: 0,
      );
      return;
    }

    final permission = await _notifications.notificationPermission();
    final deliveryDenied = permission == R9NotificationPermission.notGranted;
    final now = _clock();
    final todos = await _db.select(_db.todos).get();
    final events = await _db.select(_db.events).get();
    final reminders = await (_db.select(
      _db.reminders,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final instanceStates = await _db.select(_db.taskInstanceStates).get();

    final locale = await resolveAppLocale();
    final maskContent = await _lockActive();
    final strings = await loadNotificationStrings(
      locale: locale,
      maskContent: maskContent,
    );
    final reminderStrings = ReminderStrings(
      eventTitle: strings.eventReminderTitle,
      todoTitle: strings.todoReminderTitle,
      eventBody: strings.eventReminderBody,
      todoBody: strings.todoReminderBody,
    );

    final pending = await _pendingNotifications();
    final budget = _budget ?? _notifications.notificationBudget;

    if (deliveryDenied) {
      // Ordinary delivery is denied. The pending set must be empty rather than
      // "scheduled but muted", but the system ringing backend is a separate
      // delivery choice with its own permission path, so it must still be
      // reconciled here instead of being skipped by the early return.
      for (final row in pending) {
        await _cancel(row.id);
      }
      final desiredPlan = ReminderPlanner.plan(
        todos: todos,
        events: events,
        reminders: reminders,
        instanceStates: instanceStates,
        now: now,
        budget: budget,
        strings: reminderStrings,
      );
      final alarmsActive = await _reconcileSystemAlarms(
        desiredPlan.desired,
        const <PendingNotification>[],
        stopButton: strings.alarmStopButton,
      );
      _record(
        masked: maskContent,
        deliveryDenied: true,
        alarmsActive: alarmsActive,
        plannedCount: desiredPlan.desired.length,
        pendingCount: pending.length,
        validSnoozeCount: 0,
        horizonAt: desiredPlan.horizonAt,
      );
      return;
    }

    final pendingById = {for (final row in pending) row.id: row};

    // Snoozes are independent entities. Validate them first: an invalid one is
    // cancelled, a valid one is preserved and counts against the budget.
    final validSnoozes = <PendingNotification>[];
    final payloadsReadable = _notifications.pendingPayloadsSupported;
    for (final row in pending) {
      if (!payloadsReadable) {
        // Windows reports only the scheduled toast ids. A snooze slot id
        // belongs to one reminder; keep it while that reminder and its
        // parent are still live. A fired toast is dropped by Windows itself,
        // so a pending snooze is still in the future.
        if (_isLiveSnoozeSlot(
          row.id,
          todos: todos,
          events: events,
          reminders: reminders,
          instanceStates: instanceStates,
        )) {
          validSnoozes.add(row);
        }
        continue;
      }
      final payload = row.payload;
      if (payload == null || payload.isLegacy) continue;
      if (payload.kind != NotificationKind.snooze) continue;
      final reminderId = payload.reminderId;
      final valid =
          reminderId != null &&
          ReminderPlanner.isSnoozeStillValid(
            todos: todos,
            events: events,
            reminders: reminders,
            instanceStates: instanceStates,
            reminderId: reminderId,
            occurrenceId: payload.occurrenceId,
          );
      if (valid) {
        await _reconcileSnoozeMask(
          row: row,
          payload: payload,
          strings: strings,
          maskContent: maskContent,
          todos: todos,
          events: events,
          now: now,
        );
        validSnoozes.add(row);
      } else {
        await _cancel(row.id);
        pendingById.remove(row.id);
      }
    }

    final seriesBudget = budget - validSnoozes.length;
    final desiredPlan = ReminderPlanner.plan(
      todos: todos,
      events: events,
      reminders: reminders,
      instanceStates: instanceStates,
      now: now,
      budget: seriesBudget,
      strings: reminderStrings,
    );

    // The ringing backend is reconciled before ordinary notifications. When it
    // owns delivery (switch on and schedule accepted) the same reminders must
    // not also fire as ordinary notifications, otherwise the user is alerted
    // twice for one reminder.
    //
    // Snoozes stay ordinary notifications: they exist only as a pending
    // notification slot (there is no DB row to reconstruct them from), so
    // cancelling them here would silently drop the user's snooze on the next
    // reconcile. Series reminders are the ones that would otherwise duplicate.
    final alarmsActive = await _reconcileSystemAlarms(
      desiredPlan.desired,
      const <PendingNotification>[],
      stopButton: strings.alarmStopButton,
    );
    if (alarmsActive) {
      final snoozeIds = {for (final snooze in validSnoozes) snooze.id};
      for (final row in pending) {
        if (snoozeIds.contains(row.id)) continue;
        await _cancel(row.id);
      }
      _record(
        masked: maskContent,
        deliveryDenied: false,
        alarmsActive: true,
        plannedCount: desiredPlan.desired.length,
        pendingCount: pending.length,
        validSnoozeCount: validSnoozes.length,
        horizonAt: desiredPlan.horizonAt,
      );
      return;
    }

    final desiredById = {for (final n in desiredPlan.desired) n.id: n};

    // Fill what is missing or changed. Compare content, not just the instant:
    // a rule/recurrence change can keep the same fire time while changing the
    // occurrence identity, and a locale change changes the baked-in strings.
    for (final desired in desiredPlan.desired) {
      final current = pendingById[desired.id];
      if (current != null && _matches(current, desired)) continue;
      try {
        await _notifications.scheduleNotification(desired);
        debugPrint(
          'reminder_reconciler: scheduled ${desired.id} for '
          '${desired.fireAt.toIso8601String()}',
        );
      } catch (error) {
        // Never treat a failed call as scheduled: the next run sees it still
        // missing and retries.
        debugPrint(
          'reminder_reconciler: schedule ${desired.id} failed: $error',
        );
      }
    }

    // Cancel everything this app holds that is no longer desired. Legacy
    // payloads are cancelled here, which is also the migration path for old
    // single-slot notifications and old Snoozes.
    //
    // `pending` is the pre-schedule snapshot: an id in `desiredIds` was just
    // (re)written above, so its old payload is already gone. Cancelling it here
    // would delete the notification we just scheduled — on upgrade an old
    // reminder id can collide with a new slot id (`reminder 17` → slot 17).
    final desiredIds = desiredById.keys.toSet();
    for (final row in pending) {
      if (desiredIds.contains(row.id)) continue;
      final payload = row.payload;
      if (validSnoozes.any((snooze) => snooze.id == row.id)) continue;
      if (payload == null || payload.isLegacy) {
        await _cancel(row.id);
        continue;
      }
      if (payload.kind == NotificationKind.series) {
        await _cancel(row.id);
      }
    }

    _record(
      masked: maskContent,
      deliveryDenied: false,
      alarmsActive: false,
      plannedCount: desiredPlan.desired.length,
      pendingCount: pending.length,
      validSnoozeCount: validSnoozes.length,
      horizonAt: desiredPlan.horizonAt,
    );
  }

  void _record({
    required bool masked,
    required bool deliveryDenied,
    required bool alarmsActive,
    required int plannedCount,
    required int pendingCount,
    required int validSnoozeCount,
    DateTime? horizonAt,
  }) {
    _reconcileRuns++;
    _lastError = null;
    _lastReport = ReconcileReport(
      at: _clock(),
      supported: _notifications.supportsScheduling,
      masked: masked,
      deliveryDenied: deliveryDenied,
      alarmsActive: alarmsActive,
      plannedCount: plannedCount,
      pendingCount: pendingCount,
      validSnoozeCount: validSnoozeCount,
      horizonAt: horizonAt,
    );
  }

  /// Keeps a pending Snooze's preview aligned with the privacy-lock state
  /// without losing its fire time, payload or slot.
  Future<void> _reconcileSnoozeMask({
    required PendingNotification row,
    required NotificationPayload payload,
    required NotificationStrings strings,
    required bool maskContent,
    required List<Todo> todos,
    required List<Event> events,
    required DateTime now,
  }) async {
    String? parentTitle;
    if (payload.parentType == 'event') {
      for (final event in events) {
        if (event.id == payload.parentId) {
          parentTitle = event.summary;
          break;
        }
      }
    } else {
      for (final todo in todos) {
        if (todo.id == payload.parentId) {
          parentTitle = todo.summary;
          break;
        }
      }
    }
    final desiredTitle = maskContent
        ? strings.lockedTitle
        : (parentTitle ?? row.title);
    final desiredBody = maskContent
        ? strings.lockedBody
        : (row.body == strings.lockedBody ? strings.snoozedReminder : row.body);
    if (row.title == desiredTitle && row.body == desiredBody) return;
    try {
      await _notifications.scheduleNotification(
        ScheduledNotification(
          id: row.id,
          fireAt: payload.fireAt ?? now.add(const Duration(hours: 1)),
          title: desiredTitle,
          body: desiredBody,
          payload: payload,
        ),
      );
    } catch (error) {
      debugPrint('reminder_reconciler: re-mask snooze failed: $error');
    }
  }

  /// Whether a pending id is a snooze slot whose reminder and parent are live.
  ///
  /// Only used when the backend cannot read payloads back (Windows): the slot
  /// layout is deterministic, so the id alone identifies the reminder.
  bool _isLiveSnoozeSlot(
    int id, {
    required List<Todo> todos,
    required List<Event> events,
    required List<Reminder> reminders,
    required List<TaskInstanceState> instanceStates,
  }) {
    if (id < kReminderSlotStride) return false;
    if (id % kReminderSlotStride != kMaxSeriesSlotsPerReminder) return false;
    final reminderId = id ~/ kReminderSlotStride;
    if (reminderId <= 0 || reminderId > kMaxReminderId) return false;
    if (!reminders.any((row) => row.id == reminderId)) return false;
    // The slot id alone has no occurrence identity, so validity reduces to
    // the parent still being live (not completed/cancelled/soft-deleted).
    return ReminderPlanner.isSnoozeStillValid(
      todos: todos,
      events: events,
      reminders: reminders,
      instanceStates: instanceStates,
      reminderId: reminderId,
      occurrenceId: null,
    );
  }

  Future<List<PendingNotification>> _pendingNotifications() async {
    try {
      return await _notifications.pendingNotifications();
    } catch (error) {
      // A failed read cannot prove anything is absent, but scheduling the
      // desired set is still idempotent; cancellation waits for a later run.
      debugPrint('reminder_reconciler: pending read failed: $error');
      return const <PendingNotification>[];
    }
  }

  bool _matches(PendingNotification current, ScheduledNotification desired) {
    final payload = current.payload;
    if (payload == null || payload.isLegacy) return false;
    if (payload.kind != desired.payload.kind) return false;
    if (payload.parentType != desired.payload.parentType) return false;
    if (payload.parentId != desired.payload.parentId) return false;
    if (payload.reminderId != desired.payload.reminderId) return false;
    if (payload.occurrenceId != desired.payload.occurrenceId) return false;
    final fireAt = payload.fireAt;
    if (fireAt == null || !fireAt.isAtSameMomentAs(desired.fireAt)) {
      return false;
    }
    return current.title == desired.title && current.body == desired.body;
  }

  Future<void> _cancel(int id) async {
    try {
      await _notifications.cancel(id);
      debugPrint('reminder_reconciler: cancelled $id');
    } catch (error) {
      debugPrint('reminder_reconciler: cancel $id failed: $error');
    }
  }

  /// The system-alarm backend is a *delivery* choice over the same desired
  /// set, never a second source of truth. It is reconciled by id against the
  /// alarms the plugin actually holds, which also clears the previous fix-offset
  /// id scheme.
  Future<bool> _reconcileSystemAlarms(
    List<ScheduledNotification> series,
    List<PendingNotification> snoozes, {
    required String stopButton,
  }) async {
    final requests = <AlarmRequest>[
      for (final notification in series)
        AlarmRequest(
          id: notification.id,
          dateTime: notification.fireAt,
          title: notification.title,
          body: notification.body,
          stopButton: stopButton,
        ),
    ];
    for (final snooze in snoozes) {
      final fireAt = snooze.payload?.fireAt;
      if (fireAt == null || !fireAt.isAfter(_clock())) continue;
      requests.add(
        AlarmRequest(
          id: snooze.id,
          dateTime: fireAt,
          title: snooze.title,
          body: snooze.body,
          stopButton: stopButton,
        ),
      );
    }
    try {
      final exactAllowed = await _notifications.canScheduleExactAlarms();
      return await AlarmService.reconcile(
        requests,
        exactAlarmAllowed: exactAllowed,
      );
    } catch (error) {
      debugPrint('reminder_reconciler: alarm reconcile failed: $error');
      return false;
    }
  }
}
