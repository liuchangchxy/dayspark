import 'dart:ui' show Locale;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/reminder_planner.dart';
import 'package:dayspark/domain/records/reminder_summary.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/l10n/r9_privacy_strings.dart';

/// Notification gateway singleton provider. The real app gets the plugin-backed
/// [NotificationService]; tests override it with an in-memory OS.
final notificationServiceProvider = Provider<NotificationGateway>((ref) {
  final service = NotificationService();
  service.init().catchError((_) {});
  return service;
});

/// The next ring the reminder plan will produce, for the settings summary and
/// the reminder self-check page. Reads the same planner as the reconciler so
/// the two can never disagree about what is due next.
final reminderSummaryProvider = FutureProvider.autoDispose<ReminderSummary?>((
  ref,
) async {
  final gateway = ref.watch(notificationServiceProvider);
  if (!gateway.supportsScheduling) return null;
  final db = ref.watch(databaseProvider);
  final todos = await db.select(db.todos).get();
  final events = await db.select(db.events).get();
  final reminders = await db.select(db.reminders).get();
  final instanceStates = await db.select(db.taskInstanceStates).get();
  final now = DateTime.now();
  final plan = ReminderPlanner.plan(
    todos: todos,
    events: events,
    reminders: reminders,
    instanceStates: instanceStates,
    now: now,
    budget: gateway.notificationBudget,
    strings: const ReminderStrings(
      eventTitle: '',
      todoTitle: '',
      eventBody: '',
      todoBody: '',
    ),
  );
  final fireAts = <DateTime>[for (final n in plan.desired) n.fireAt];
  try {
    final pending = await gateway.pendingNotifications();
    for (final row in pending) {
      final payload = row.payload;
      if (payload != null &&
          payload.kind == NotificationKind.snooze &&
          payload.fireAt != null) {
        fireAts.add(payload.fireAt!);
      }
    }
  } catch (_) {
    // Pending snoozes are a refinement; the planned set is still the summary.
  }
  return summarizeReminders(fireAts, now: now);
});

/// Title/body strings for scheduled notifications, resolved without a
/// BuildContext (scheduling runs outside the widget tree).
class NotificationStrings {
  const NotificationStrings({
    required this.eventReminderTitle,
    required this.todoReminderTitle,
    required this.eventReminderBody,
    required this.todoReminderBody,
    required this.alarmStopButton,
    required this.snoozedReminder,
    required this.lockedTitle,
    required this.lockedBody,
  });

  final String eventReminderTitle;
  final String todoReminderTitle;
  final String eventReminderBody;
  final String todoReminderBody;
  final String alarmStopButton;
  final String snoozedReminder;
  final String lockedTitle;
  final String lockedBody;
}

/// Resolves notification strings for [locale], or the persisted app locale,
/// or the platform locale — in that order. When [maskContent] is true (privacy
/// lock enabled) titles and bodies use generic copy that reveals no record
/// text; payload and actions are untouched.
Future<NotificationStrings> loadNotificationStrings({
  Locale? locale,
  bool maskContent = false,
}) async {
  final resolved = await resolveAppLocale(override: locale);
  final l = await AppLocalizations.delegate.load(resolved);
  final privacy = R9PrivacyStrings(resolved);
  return NotificationStrings(
    eventReminderTitle: maskContent ? privacy.notificationLockedTitle : l.eventReminder,
    todoReminderTitle: maskContent ? privacy.notificationLockedTitle : l.todoReminder,
    eventReminderBody: maskContent ? privacy.notificationLockedBody : l.eventStartingSoon,
    todoReminderBody: maskContent ? privacy.notificationLockedBody : l.taskDueSoon,
    alarmStopButton: l.alarmStopButton,
    snoozedReminder: l.snoozedReminder,
    lockedTitle: privacy.notificationLockedTitle,
    lockedBody: privacy.notificationLockedBody,
  );
}

/// Reminders for a specific event.
final eventRemindersProvider = StreamProvider.family<List<Reminder>, int>((
  ref,
  eventId,
) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.reminders)..where(
        (t) => t.parentType.equals('event') & t.parentId.equals(eventId),
      ))
      .watch();
});

/// Reminders for a specific todo.
final todoRemindersProvider = StreamProvider.family<List<Reminder>, int>((
  ref,
  todoId,
) {
  final db = ref.watch(databaseProvider);
  return (db.select(db.reminders)
        ..where((t) => t.parentType.equals('todo') & t.parentId.equals(todoId)))
      .watch();
});

/// Exception thrown when a user-initiated write tries to add or modify a
/// one-time reminder whose trigger time is not strictly after [now].
///
/// Sync replay and backup restore call [ReminderWriter] directly and are not
/// blocked by this check.
class PastReminderTriggerException implements Exception {
  const PastReminderTriggerException({
    required this.triggerTime,
    required this.now,
  });

  final DateTime triggerTime;
  final DateTime now;

  @override
  String toString() =>
      'Reminder trigger time $triggerTime must be strictly after $now.';
}

/// Clock seam used by active one-time reminder validation so tests can fix
/// `now` deterministically.
final reminderNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// Returns `true` when a user-initiated reminder trigger is allowed.
///
/// Repeating records (`isRecurring == true`) expand reminders per occurrence in
/// [ReminderPlanner], so an initial trigger in the past does not invalidate the
/// whole series. One-time reminders must be strictly after [now].
bool isActiveReminderTriggerAllowed(
  DateTime triggerTime, {
  required bool isRecurring,
  DateTime? now,
}) {
  if (isRecurring) return true;
  return triggerTime.isAfter(now ?? DateTime.now());
}

/// Returns the first trigger time that violates the active one-time future
/// requirement, or `null` when every trigger is allowed.
DateTime? findPastOneTimeReminder(
  Iterable<DateTime> triggerTimes, {
  required bool isRecurring,
  DateTime? now,
}) {
  if (isRecurring) return null;
  final reference = now ?? DateTime.now();
  for (final triggerTime in triggerTimes) {
    if (!triggerTime.isAfter(reference)) return triggerTime;
  }
  return null;
}

/// Shared active-write guard for one-time reminders.
///
/// Kept above [ReminderWriter] so sync replay and backup restore can persist
/// historical reminder rows without rejection.
void requireFutureOneTimeReminder(
  DateTime triggerTime, {
  required bool isRecurring,
  DateTime? now,
}) {
  final reference = now ?? DateTime.now();
  if (!isActiveReminderTriggerAllowed(
    triggerTime,
    isRecurring: isRecurring,
    now: reference,
  )) {
    throw PastReminderTriggerException(
      triggerTime: triggerTime,
      now: reference,
    );
  }
}

Future<bool> _isReminderParentRecurring(
  AppDatabase db, {
  required String parentType,
  required int parentId,
}) async {
  if (parentType == 'event') {
    final event = await (db.select(
      db.events,
    )..where((t) => t.id.equals(parentId))).getSingleOrNull();
    return event != null && (event.rrule?.trim().isNotEmpty ?? false);
  }
  final todo = await (db.select(
    db.todos,
  )..where((t) => t.id.equals(parentId))).getSingleOrNull();
  if (todo == null) return false;
  return (todo.rrule?.trim().isNotEmpty ?? false) ||
      (todo.recurrenceRule?.trim().isNotEmpty ?? false);
}

/// Create a reminder and schedule a notification.
final createReminderProvider =
    Provider<
      Future<int> Function({
        required String parentType,
        required int parentId,
        required DateTime triggerTime,
        bool validateFuture,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      final readNow = ref.read(reminderNowProvider);
      return ({
        required parentType,
        required parentId,
        required triggerTime,
        bool validateFuture = true,
      }) => RecordScope.run(db, (tx) async {
        if (validateFuture) {
          final isRecurring = await _isReminderParentRecurring(
            db,
            parentType: parentType,
            parentId: parentId,
          );
          requireFutureOneTimeReminder(
            triggerTime,
            isRecurring: isRecurring,
            now: readNow(),
          );
        }
        return ReminderWriter.add(
          db,
          tx,
          parentType: parentType,
          parentId: parentId,
          triggerTime: triggerTime,
        );
      });
    });

/// Cancels notifications and deletes reminder rows for a parent.
final clearRemindersProvider = Provider<Future<void> Function(String, int)>((
  ref,
) {
  final db = ref.read(databaseProvider);
  return (String parentType, int parentId) => RecordScope.run(
    db,
    (tx) => ReminderWriter.clear(db, tx, parentType, parentId),
  );
});

final updateReminderProvider = Provider<Future<void> Function(int, DateTime)>((
  ref,
) {
  final db = ref.read(databaseProvider);
  final readNow = ref.read(reminderNowProvider);
  return (int id, DateTime triggerTime) => RecordScope.run(db, (tx) async {
    final row = await (db.select(
      db.reminders,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row != null) {
      final isRecurring = await _isReminderParentRecurring(
        db,
        parentType: row.parentType,
        parentId: row.parentId,
      );
      requireFutureOneTimeReminder(
        triggerTime,
        isRecurring: isRecurring,
        now: readNow(),
      );
    }
    await ReminderWriter.updateTrigger(db, tx, id, triggerTime);
  });
});

/// Delete a reminder and cancel its notification.
final deleteReminderProvider = Provider<Future<void> Function(int)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) =>
      RecordScope.run(db, (tx) => ReminderWriter.delete(db, tx, id));
});

/// Quick-add default reminders when creating an event (5min, 15min before).
final addDefaultEventRemindersProvider =
    Provider<
      Future<void> Function({required int eventId, required DateTime startDt})
    >((ref) {
      final createReminder = ref.read(createReminderProvider);
      return ({required eventId, required startDt}) async {
        const offsets = [Duration(minutes: 5), Duration(minutes: 15)];
        for (final offset in offsets) {
          final triggerTime = startDt.subtract(offset);
          if (triggerTime.isAfter(DateTime.now())) {
            await createReminder(
              parentType: 'event',
              parentId: eventId,
              triggerTime: triggerTime,
            );
          }
        }
      };
    });

/// Quick-add default reminders when creating a todo (1 day, 1 hour before due).
final addDefaultTodoRemindersProvider =
    Provider<
      Future<void> Function({required int todoId, required DateTime? dueDate})
    >((ref) {
      final createReminder = ref.read(createReminderProvider);
      return ({required todoId, required dueDate}) async {
        if (dueDate == null) return;

        final offsets = [const Duration(hours: 1), const Duration(days: 1)];
        for (final offset in offsets) {
          final triggerTime = dueDate.subtract(offset);
          if (triggerTime.isAfter(DateTime.now())) {
            await createReminder(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: triggerTime,
            );
          }
        }
      };
    });
