import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/timezone.dart' as tz;

import '../../domain/providers/attachments_provider.dart';
import '../../domain/providers/database_provider.dart';
import '../../domain/providers/events_provider.dart';
import '../../domain/providers/reminders_provider.dart';
import '../../domain/providers/tags_provider.dart';
import '../../domain/providers/todo_defaults_provider.dart';
import '../../domain/providers/task_allocations_provider.dart';
import '../../domain/providers/todos_provider.dart';
import '../../domain/records/record_scope.dart';
import '../../domain/records/todo_recurrence.dart';
import '../../domain/utils/default_calendar.dart';
import '../../domain/utils/due_semantics.dart';
import '../../domain/utils/effort.dart';
import '../../l10n/r9_strings.dart';
import 'composer_draft.dart';
import 'data.dart';
import 'format.dart';
import 'inline_tags.dart';
import 'tokens.dart';

/// What a successful shared write produced. Both L0 capture and the L1/L2
/// composer surface consume this one path (R12 §6.8 clause 1).
class R9ComposerCreated {
  const R9ComposerCreated({
    required this.id,
    required this.isTodo,
    required this.title,
    this.planDropped = false,
  });

  final int id;
  final bool isTodo;
  final String title;
  final bool planDropped;
}

enum R9ComposerSubmitFailure {
  titleRequired,
  noCalendar,
  eventEndAfterStart,
  reminderInPast,
  invalidRecurrence,
  cancelled,
  writeFailed,
}

class R9ComposerSubmitResult {
  const R9ComposerSubmitResult.created(R9ComposerCreated this.created)
    : failure = null,
      error = null;

  const R9ComposerSubmitResult.failed(this.failure, {this.error})
    : created = null;

  final R9ComposerCreated? created;
  final R9ComposerSubmitFailure? failure;
  final Object? error;

  bool get isCreated => created != null;
}

/// The single write path for every creation tier. It validates, asks the
/// plan/repeat confirmation when needed, and commits the draft transactionally.
/// It does not close the draft or show feedback: L0 and L1/L2 present their own
/// success/failure surfaces.
Future<R9ComposerSubmitResult> submitR9ComposerDraft({
  required BuildContext context,
  required WidgetRef ref,
  required R9ComposerDraft draft,
}) async {
  // Inline `#tag` tokens become real tags on submit; the title keeps the rest.
  final inline = parseR9InlineTags(draft.title);
  final title = inline.cleanTitle;
  if (title.isEmpty) {
    return const R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.titleRequired,
    );
  }
  final isRecurring = (draft.repeatRule ?? '').trim().isNotEmpty;
  if (findPastOneTimeReminder(
        draft.reminders,
        isRecurring: isRecurring,
        now: ref.read(reminderNowProvider)(),
      ) !=
      null) {
    return const R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.reminderInPast,
    );
  }
  draft = await _withInlineTagIds(ref, draft, inline.names);
  final calendars = ref.read(r9CalendarsProvider);
  final calendarId =
      draft.calendarId ??
      (calendars.isEmpty ? null : resolveDefaultCalendar(calendars.values)?.id);
  if (calendarId == null) {
    return const R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.noCalendar,
    );
  }
  if (!draft.isTodo) {
    final start = draft.eventStart ?? DateTime.now();
    final end = draft.eventEnd ?? start.add(const Duration(hours: 1));
    if (!draft.eventAllDay && !end.isAfter(start)) {
      return const R9ComposerSubmitResult.failed(
        R9ComposerSubmitFailure.eventEndAfterStart,
      );
    }
  }
  try {
    if (draft.isTodo) {
      // Before anything is written, check whether the requested plan lands on
      // a real instance of the repeat rule. Silently dropping it after the
      // save told the user too late; they should choose.
      var writePlan = true;
      if (draft.hasPlan && draft.repeatRule != null) {
        final anchor = draft.due ?? r9Day(DateTime.now());
        final spec = buildTodoRecurrenceSpec(draft, anchor);
        if (spec != null) {
          final matches = planFallsOnOccurrenceOrNull(spec, draft.planStart!);
          if (matches == null) {
            return const R9ComposerSubmitResult.failed(
              R9ComposerSubmitFailure.invalidRecurrence,
            );
          }
          if (!matches) {
            if (!context.mounted) {
              return const R9ComposerSubmitResult.failed(
                R9ComposerSubmitFailure.cancelled,
              );
            }
            final saveWithoutPlan = await _confirmPlanOutsideRule(context);
            if (saveWithoutPlan == null) {
              return const R9ComposerSubmitResult.failed(
                R9ComposerSubmitFailure.cancelled,
              );
            }
            writePlan = !saveWithoutPlan;
          }
        }
      }
      final created = await _createTodo(
        ref,
        draft,
        title,
        calendarId,
        writePlan: writePlan,
      );
      return R9ComposerSubmitResult.created(created);
    }
    final created = await _createEvent(ref, draft, title, calendarId);
    return R9ComposerSubmitResult.created(created);
  } on PastReminderTriggerException catch (error) {
    debugPrint('r9 composer: reminder in past: $error');
    return R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.reminderInPast,
      error: error,
    );
  } on FormatException catch (error) {
    debugPrint('r9 composer: invalid recurrence: $error');
    return R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.invalidRecurrence,
      error: error,
    );
  } on ArgumentError catch (error) {
    debugPrint('r9 composer: invalid input: $error');
    return R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.writeFailed,
      error: error,
    );
  } on StateError catch (error) {
    debugPrint('r9 composer: rejected state: $error');
    return R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.writeFailed,
      error: error,
    );
  } catch (error) {
    debugPrint('r9 composer: write failed: $error');
    return R9ComposerSubmitResult.failed(
      R9ComposerSubmitFailure.writeFailed,
      error: error,
    );
  }
}

/// Maps inline `#tag` names onto tag ids, creating a tag the first time it is
/// used. Existing names match case-insensitively; ids already on the draft are
/// kept and deduplicated.
Future<R9ComposerDraft> _withInlineTagIds(
  WidgetRef ref,
  R9ComposerDraft draft,
  List<String> names,
) async {
  if (names.isEmpty) return draft;
  final existing = ref.read(r9TagsProvider);
  final idByName = {for (final tag in existing) tag.name.toLowerCase(): tag.id};
  final ids = <int>[...draft.tags];
  for (final name in names) {
    final key = name.toLowerCase();
    var id = idByName[key];
    if (id == null) {
      id = await ref.read(createTagProvider)(name: name);
      idByName[key] = id;
    }
    if (!ids.contains(id)) ids.add(id);
  }
  return draft.copyWith(tags: ids);
}

Future<bool?> _confirmPlanOutsideRule(BuildContext context) {
  return showDialog<bool>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: dialogContext.r9.surface,
      title: Text(r9s.planRuleMismatchTitle, style: R9Type.sheetTitle),
      content: Text(
        r9s.planOutsideRule,
        style: R9Type.body.copyWith(color: dialogContext.r9.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(r9s.adjustPlan),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(r9s.saveWithoutPlan),
        ),
      ],
    ),
  );
}

/// True when the plan's day is an occurrence of [spec], false when it misses
/// every occurrence on that day, or null when the rule itself cannot be
/// expanded (fail closed instead of silently allowing an unchecked plan).
bool? planFallsOnOccurrenceOrNull(RecurrenceSpec spec, DateTime planStart) {
  try {
    ensureTodoRecurrenceTimeZonesInitialized();
    final day = r9Day(planStart);
    final nextDay = r9AddDays(day, 1);
    final RecurrenceWindow window;
    if (spec.anchor.valueType == RecurrenceValueType.date) {
      window = LocalDateWindow(
        startInclusive: LocalDate(day.year, day.month, day.day),
        endExclusive: LocalDate(nextDay.year, nextDay.month, nextDay.day),
      );
    } else {
      window = InstantWindow(
        startInclusive: day.toUtc(),
        endExclusive: nextDay.toUtc(),
      );
    }
    return const RecurrenceEngine()
        .expand(spec, window: window, limit: 1)
        .isNotEmpty;
  } catch (error) {
    debugPrint('r9 composer: plan/rule check failed: $error');
    return null;
  }
}

/// True when the plan's day is an occurrence of [spec].
bool planFallsOnOccurrence(RecurrenceSpec spec, DateTime planStart) =>
    planFallsOnOccurrenceOrNull(spec, planStart) ?? false;

RecurrenceSpec? buildTodoRecurrenceSpec(
  R9ComposerDraft draft,
  DateTime anchor,
) {
  final rule = draft.repeatRule;
  if (rule == null) return null;
  ensureTodoRecurrenceTimeZonesInitialized();
  final local = anchor.toLocal();
  final dateOnly = !draft.dueHasTime;
  return RecurrenceSpec.parse(
    anchor: RecurrenceAnchor(
      source: RecurrenceAnchorSource.due,
      value: dateOnly
          ? LocalDate(local.year, local.month, local.day)
          : LocalDateTime(
              local.year,
              local.month,
              local.day,
              local.hour,
              local.minute,
              0,
            ),
    ),
    timeZone: tz.local.name,
    rrule: rule,
  );
}

/// Reads every staged attachment before the transaction opens: a source file
/// that has disappeared must fail the save while the draft is still intact,
/// never halfway through the write.
Future<List<List<int>>> _resolveAttachmentBytes(
  WidgetRef ref,
  R9ComposerDraft draft,
) async {
  final stage = ref.read(stageAttachmentProvider);
  return [
    for (final attachment in draft.attachments)
      await stage(
        bytes: attachment.bytes,
        sourcePath: attachment.sourcePath,
        fileName: attachment.fileName,
      ),
  ];
}

Future<R9ComposerCreated> _createTodo(
  WidgetRef ref,
  R9ComposerDraft draft,
  String title,
  int calendarId, {
  bool writePlan = true,
}) async {
  final anchor = draft.due ?? r9Day(DateTime.now());
  final spec = buildTodoRecurrenceSpec(draft, anchor);
  // Default reminder time: only fills records that carry no reminder of their
  // own, and only when the resulting instant is still in the future.
  final defaultReminder = draft.reminders.isEmpty
      ? defaultReminderFor(
          anchor: draft.due ?? draft.planStart ?? r9Day(DateTime.now()),
          minutesOfDay: await readDefaultReminderMinutes(),
          now: ref.read(reminderNowProvider)(),
        )
      : null;
  final due = draft.due == null
      ? null
      : dueValueFor(draft.due, withTime: draft.dueHasTime);
  final bytes = await _resolveAttachmentBytes(ref, draft);
  final stagedFiles = <String?>[];
  final uploaded = <({int id, List<int>? bytes})>[];
  final db = ref.read(databaseProvider);
  late final int id;
  var planDropped = !writePlan && draft.hasPlan;
  try {
    // §P0: one transaction owns the to-do, its tags, reminders, attachments
    // and plan. A failure leaves none of them behind, so a retry cannot
    // duplicate a half-written record.
    await RecordScope.run(db, (tx) async {
      id = await ref.read(createTodoProvider)(
        calendarId: calendarId,
        summary: title,
        priority: draft.priority,
        status: 'NEEDS-ACTION',
        dueDate: due,
        dueHasTime: due == null
            ? null
            : dueKindFor(due, withTime: draft.dueHasTime),
        description: draft.notes.trim().isEmpty ? null : draft.notes.trim(),
        rrule: draft.repeatRule,
        recurrenceSpec: spec,
        effortMinutes: normalizeEffortMinutes(draft.effortMinutes),
      );
      await _writeAssociations(
        ref,
        tx,
        id,
        draft,
        parentType: 'todo',
        bytes: bytes,
        stagedFiles: stagedFiles,
        uploaded: uploaded,
        extraReminders: [if (defaultReminder != null) defaultReminder],
      );
      // R12 #3: template subtasks become real child to-dos in the same
      // transaction. They inherit the parent calendar and carry no reminders,
      // repeat rule, tags or attachments of their own.
      for (final subtask in draft.subtasks) {
        final subtaskTitle = subtask.title.trim();
        if (subtaskTitle.isEmpty) continue;
        await ref.read(createTodoProvider)(
          calendarId: calendarId,
          summary: subtaskTitle,
          priority: subtask.priority,
          status: 'NEEDS-ACTION',
          effortMinutes: normalizeEffortMinutes(subtask.effortMinutes),
          parentId: id,
        );
      }
      if (draft.hasPlan && writePlan) {
        planDropped = !await _writePlan(ref, id, draft);
      }
    });
  } catch (error) {
    await ref.read(discardStagedFilesProvider)(stagedFiles);
    rethrow;
  }
  // Blobs leave the transaction once the rows are committed. A deferred
  // upload is not a failed save: the to-do exists and must not be retried.
  try {
    await ref.read(uploadAttachmentsProvider)(uploaded);
  } catch (error) {
    debugPrint('r9 composer: attachment upload deferred: $error');
  }
  return R9ComposerCreated(
    id: id,
    isTodo: true,
    title: title,
    planDropped: planDropped,
  );
}

Future<R9ComposerCreated> _createEvent(
  WidgetRef ref,
  R9ComposerDraft draft,
  String title,
  int calendarId,
) async {
  final start = draft.eventStart ?? DateTime.now();
  final end = draft.eventEnd ?? start.add(const Duration(hours: 1));
  final defaultReminder = draft.reminders.isEmpty
      ? defaultReminderFor(
          anchor: draft.eventStart,
          minutesOfDay: await readDefaultReminderMinutes(),
          now: ref.read(reminderNowProvider)(),
        )
      : null;
  final bytes = await _resolveAttachmentBytes(ref, draft);
  final stagedFiles = <String?>[];
  final uploaded = <({int id, List<int>? bytes})>[];
  final db = ref.read(databaseProvider);
  late final int id;
  try {
    await RecordScope.run(db, (tx) async {
      id = await ref.read(createEventProvider)(
        calendarId: calendarId,
        summary: title,
        startDt: draft.eventAllDay ? r9Day(start) : start,
        // `eventEnd` already holds an exclusive midnight for an all-day range
        // (the event-time picker and the seed both produce it). Adding another
        // day here made every all-day event one day too long.
        endDt: draft.eventAllDay ? r9Day(end) : end,
        isAllDay: draft.eventAllDay,
        description: draft.notes.trim().isEmpty ? null : draft.notes.trim(),
        location: draft.location.trim().isEmpty ? null : draft.location.trim(),
        rrule: draft.repeatRule,
      );
      await _writeAssociations(
        ref,
        tx,
        id,
        draft,
        parentType: 'event',
        bytes: bytes,
        stagedFiles: stagedFiles,
        uploaded: uploaded,
        extraReminders: [if (defaultReminder != null) defaultReminder],
      );
    });
  } catch (error) {
    await ref.read(discardStagedFilesProvider)(stagedFiles);
    rethrow;
  }
  try {
    await ref.read(uploadAttachmentsProvider)(uploaded);
  } catch (error) {
    debugPrint('r9 composer: attachment upload deferred: $error');
  }
  return R9ComposerCreated(id: id, isTodo: false, title: title);
}

Future<void> _writeAssociations(
  WidgetRef ref,
  RecordScope tx,
  int id,
  R9ComposerDraft draft, {
  required String parentType,
  required List<List<int>> bytes,
  required List<String?> stagedFiles,
  required List<({int id, List<int>? bytes})> uploaded,
  List<DateTime> extraReminders = const [],
}) async {
  for (final tagId in draft.tags) {
    if (parentType == 'todo') {
      await ref.read(addTagToTodoProvider)(todoId: id, tagId: tagId);
    } else {
      await ref.read(addTagToEventProvider)(eventId: id, tagId: tagId);
    }
  }
  for (final time in [...draft.reminders, ...extraReminders]) {
    await ref.read(createReminderProvider)(
      parentType: parentType,
      parentId: id,
      triggerTime: time,
    );
  }
  final insertRow = ref.read(insertAttachmentRowProvider);
  for (var index = 0; index < draft.attachments.length; index++) {
    final attachment = draft.attachments[index];
    final stage = await insertRow(
      tx,
      parentType: parentType,
      parentId: id,
      fileName: attachment.fileName,
      mimeType: attachment.mimeType,
      data: bytes[index],
      onFileWritten: stagedFiles.add,
    );
    uploaded.add((id: stage.id, bytes: bytes[index]));
  }
}

/// Writes the plan. A recurring to-do must name the real occurrence it serves;
/// if the chosen interval misses every instance the plan is dropped and the
/// caller says so — nothing is written against a fake occurrence.
Future<bool> _writePlan(
  WidgetRef ref,
  int todoId,
  R9ComposerDraft draft,
) async {
  final start = draft.planStart;
  final end = draft.planEnd;
  if (start == null || end == null) return false;
  final db = ref.read(databaseProvider);
  final todo = await (db.select(
    db.todos,
  )..where((row) => row.id.equals(todoId))).getSingleOrNull();
  if (todo == null) return false;
  String? occurrenceId;
  if (r9TodoRecurring(todo)) {
    final occurrence = r9OccurrenceOn(todo, start);
    if (occurrence == null) return false;
    occurrenceId = occurrence.occurrenceId;
  }
  await ref.read(createTaskAllocationProvider)(
    todoId: todoId,
    startAt: start,
    endAt: end,
    occurrenceId: occurrenceId,
  );
  return true;
}
