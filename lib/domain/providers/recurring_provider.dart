import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series_writer.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark/domain/services/recurring_overview.dart';
import 'package:drift/drift.dart' show TableUpdateQuery, Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rrule/rrule.dart';

/// Live overview of every repeating to-do and event.
///
/// The family key is the moment the page evaluates "next occurrence" at, so
/// tests can pin it and the page can advance it with the shared minute clock.
/// Every write through the providers below lands in the watched tables, so the
/// stream refreshes the list without a manual reload.
final recurringOverviewProvider = StreamProvider.autoDispose
    .family<RecurringOverview, DateTime>((ref, now) {
      final db = ref.watch(databaseProvider);

      Future<RecurringOverview> load() async {
        final todos = await db.select(db.todos).get();
        final states = await db.select(db.taskInstanceStates).get();
        final events = await db.select(db.events).get();
        return buildRecurringOverview(
          todos: todos,
          instanceStates: states,
          events: events,
          now: now,
        );
      }

      Stream<RecurringOverview> stream() async* {
        yield await load();
        await for (final _ in db.tableUpdates(
          TableUpdateQuery.onAllTables([
            db.todos,
            db.taskInstanceStates,
            db.events,
          ]),
        )) {
          yield await load();
        }
      }

      return stream();
    });

/// The management actions a batch can carry out.
enum RecurringAction { pause, resume, end }

final class RecurringBatchOutcome {
  const RecurringBatchOutcome({
    required this.succeeded,
    required this.failed,
    required this.deleted,
    required this.failures,
    this.failedKeys = const {},
  });

  final int succeeded;
  final int failed;

  /// How many ended series had no occurrence left and moved to Trash.
  final int deleted;
  final List<String> failures;

  /// [RecurringSeriesItem.key] of the rows that failed, so the page can keep
  /// them selected for a retry.
  final Set<String> failedKeys;

  bool get hasFailures => failed > 0;
}

/// Pauses (status CANCELLED) or resumes (status NEEDS-ACTION) one repeating
/// to-do through [TodoWriter.updateTodo] so the outbox, revision window and
/// change bus follow the normal write entry. Only a confirmed recurrence can
/// be paused: legacy and unsupported rules are refused rather than guessed.
final setTodoSeriesPausedProvider =
    Provider<Future<void> Function({required int todoId, required bool paused})>(
      (ref) {
        final db = ref.read(databaseProvider);
        return ({required int todoId, required bool paused}) => RecordScope.run(
          db,
          (tx) => _setTodoPaused(db, tx, todoId, paused: paused),
        );
      },
    );

/// Ends one repeating event by cutting its rule at the last occurrence that
/// has already started. Returns true when nothing had occurred yet and the
/// event was moved to Trash instead.
final endEventSeriesProvider =
    Provider<Future<bool> Function({required int eventId})>((ref) {
      final db = ref.read(databaseProvider);
      return ({required int eventId}) => RecordScope.run(
        db,
        (tx) => _endEventSeries(db, tx, eventId, now: DateTime.now()),
      );
    });

/// Runs [action] on every selected series, each in its own [RecordScope]
/// transaction. One refusal never rolls back the others; the caller reports
/// the counts and keeps the failed rows selected.
///
/// - [RecurringAction.pause]/[resume] apply only to repeating to-dos.
/// - [RecurringAction.end] reuses [TodoSeriesWriter.endSeries] for to-dos and
///   cuts the rule for events.
final batchRecurringActionProvider =
    Provider<
      Future<RecurringBatchOutcome> Function({
        required List<RecurringSeriesItem> items,
        required RecurringAction action,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return ({required items, required action}) async {
        var succeeded = 0;
        var failed = 0;
        var deleted = 0;
        final failures = <String>[];
        final failedKeys = <String>{};
        for (final item in items) {
          try {
            switch (action) {
              case RecurringAction.pause:
              case RecurringAction.resume:
                if (item.kind != RecurringKind.todo) {
                  throw StateError(
                    'Only repeating to-dos can be paused or resumed.',
                  );
                }
                await RecordScope.run(
                  db,
                  (tx) => _setTodoPaused(
                    db,
                    tx,
                    item.id,
                    paused: action == RecurringAction.pause,
                  ),
                );
              case RecurringAction.end:
                if (item.kind == RecurringKind.todo) {
                  final outcome = await RecordScope.run(
                    db,
                    (tx) => TodoSeriesWriter.endSeries(
                      db,
                      tx,
                      todoId: item.id,
                    ),
                  );
                  if (outcome.deleted) deleted++;
                } else {
                  final removed = await RecordScope.run(
                    db,
                    (tx) => _endEventSeries(
                      db,
                      tx,
                      item.id,
                      now: DateTime.now(),
                    ),
                  );
                  if (removed) deleted++;
                }
            }
            succeeded++;
          } catch (error) {
            failed++;
            failedKeys.add(item.key);
            failures.add('${item.key}: $error');
          }
        }
        return RecurringBatchOutcome(
          succeeded: succeeded,
          failed: failed,
          deleted: deleted,
          failures: List.unmodifiable(failures),
          failedKeys: Set.unmodifiable(failedKeys),
        );
      };
    });

Future<void> _setTodoPaused(
  AppDatabase db,
  RecordScope tx,
  int todoId, {
  required bool paused,
}) async {
  final todo = await (db.select(
    db.todos,
  )..where((row) => row.id.equals(todoId))).getSingleOrNull();
  if (todo == null || todo.deletedAt != null) {
    throw StateError('Todo does not exist.');
  }
  if (todo.rrule == null || todo.rrule!.isEmpty) {
    throw StateError('Todo is not recurring.');
  }
  final recurrence = TodoRecurrence.fromTodo(todo);
  if (recurrence.isUnknownLegacy || recurrence.spec == null) {
    throw StateError(
      'A confirmed recurrence is required to pause or resume a series.',
    );
  }
  if (todo.status == 'COMPLETED') {
    throw StateError('A completed to-do cannot be paused.');
  }
  final target = paused ? 'CANCELLED' : 'NEEDS-ACTION';
  if (todo.status == target) return;
  await TodoWriter.updateTodo(
    db,
    tx,
    todoId,
    TodosCompanion(status: Value(target), updatedAt: Value(DateTime.now())),
  );
}

/// Cuts a repeating event's rule so its last occurrence is the last one that
/// already started. A series with no started occurrence is moved to Trash,
/// mirroring [TodoSeriesWriter.endSeries]. Returns true when trashed.
Future<bool> _endEventSeries(
  AppDatabase db,
  RecordScope tx,
  int eventId, {
  required DateTime now,
}) async {
  final event = await (db.select(
    db.events,
  )..where((row) => row.id.equals(eventId))).getSingleOrNull();
  if (event == null || event.deletedAt != null) {
    throw StateError('Event does not exist.');
  }
  final raw = event.rrule?.trim();
  if (raw == null || raw.isEmpty) {
    throw StateError('Event is not recurring.');
  }
  final rule = _parseEventRule(raw);
  if (!_standardFrequency(rule.frequency)) {
    throw StateError('This repeat rule is not supported for ending.');
  }
  final compare = event.isAllDay
      ? DateTime(now.year, now.month, now.day)
      : now;
  final last = _lastEventOccurrenceAtOrBefore(event, rule, compare);
  if (last == null) {
    await EventWriter.softDelete(db, tx, eventId);
    return true;
  }
  final truncated = _truncateEventRule(raw, last, allDay: event.isAllDay);
  // Refuse a rule the app itself could not expand back; never write a guess.
  _parseEventRule(truncated);
  await EventWriter.update(
    db,
    tx,
    eventId,
    EventsCompanion(rrule: Value(truncated), updatedAt: Value(now)),
  );
  return false;
}

RecurrenceRule _parseEventRule(String raw) => RecurrenceRule.fromString(
  raw.startsWith('RRULE:') ? raw : 'RRULE:$raw',
);

bool _standardFrequency(Frequency frequency) =>
    frequency == Frequency.daily ||
    frequency == Frequency.weekly ||
    frequency == Frequency.monthly ||
    frequency == Frequency.yearly;

DateTime? _lastEventOccurrenceAtOrBefore(
  Event event,
  RecurrenceRule rule,
  DateTime compare,
) {
  final startFields = _wallFields(event.startDt);
  final compareFields = _wallFields(compare);
  final perPeriod = switch (rule.frequency) {
    Frequency.daily => 1,
    Frequency.weekly => 7,
    Frequency.monthly => 31,
    Frequency.yearly => 366,
    _ => 366,
  };
  final lookback = perPeriod * rule.actualInterval + 2;
  final after = compareFields.subtract(Duration(days: lookback));
  // A bounded rule may have finished long before the lookback window, so it
  // must be scanned from its anchor; otherwise its last occurrence is missed
  // and an already-ended series would be trashed instead of cut.
  final bounded = rule.count != null || rule.until != null;
  DateTime? last;
  var scanned = 0;
  for (final instance in rule.getInstances(
    start: startFields,
    after: !bounded && after.isAfter(startFields) ? after : null,
    includeAfter: true,
  )) {
    if (++scanned > 50000) break;
    final local = _fromWallFields(instance);
    if (local.isAfter(compare)) break;
    last = local;
  }
  return last;
}

String _truncateEventRule(String raw, DateTime last, {required bool allDay}) {
  final prefixed = raw.startsWith('RRULE:');
  final body = prefixed ? raw.substring(6) : raw;
  final kept = body
      .split(';')
      .where((part) {
        final upper = part.trim().toUpperCase();
        return !upper.startsWith('COUNT=') && !upper.startsWith('UNTIL=');
      })
      .where((part) => part.trim().isNotEmpty)
      .toList();
  String two(int value) => value.toString().padLeft(2, '0');
  final String until;
  if (allDay) {
    until =
        '${last.year.toString().padLeft(4, '0')}'
        '${two(last.month)}${two(last.day)}';
  } else {
    // The rrule package expands wall-clock fields as if they were UTC, so the
    // UNTIL stamp is the last occurrence's own wall-clock fields, not a UTC
    // conversion of the device zone.
    until =
        '${last.year.toString().padLeft(4, '0')}'
        '${two(last.month)}${two(last.day)}T'
        '${two(last.hour)}${two(last.minute)}${two(last.second)}Z';
  }
  final bodyOut = [...kept, 'UNTIL=$until'].join(';');
  return prefixed ? 'RRULE:$bodyOut' : bodyOut;
}

DateTime _wallFields(DateTime value) => DateTime.utc(
  value.year,
  value.month,
  value.day,
  value.hour,
  value.minute,
  value.second,
);

DateTime _fromWallFields(DateTime value) => DateTime(
  value.year,
  value.month,
  value.day,
  value.hour,
  value.minute,
  value.second,
);
