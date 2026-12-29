import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/utils/r9_nlp.dart';
import 'format.dart';
import 'state.dart';

/// R13 P2-8: local key holding the last non-empty composer draft.
/// Device-only (never synced), so a forced stop and relaunch can continue a
/// half-written entry without changing the in-session draft semantics.
const String r9ComposerDraftPrefKey = 'r9_composer_draft';

/// The live composer draft.
///
/// The prototype keeps exactly one draft per session: closing the composer
/// hides it, it does not destroy it, and reopening continues where the user
/// left off. That contract is what makes "write half a to-do, go look at the
/// calendar, come back" work — so the draft lives in a provider, not in a
/// widget's `State`, and the surface is a pure projection of this value.
enum R9ComposerKind { todo, event }

enum R9ComposerOrigin { today, todo, calendar }

/// What produced the draft, so the surface can prefill the fields that entry
/// implies (a calendar slot fills a plan, Search marks the origin).
class R9ComposerSeed {
  const R9ComposerSeed({
    this.kind = R9ComposerKind.todo,
    this.origin = R9ComposerOrigin.today,
    this.date,
    this.start,
    this.end,
    this.allDay = false,
    this.title,
    this.notes,
    this.location,
    this.priority = 0,
    this.planStart,
    this.planEnd,
    this.due,
    this.dueHasTime = false,
    this.calendarId,
    this.tags = const [],
    this.repeatRule,
    this.effortMinutes,
    this.subtasks = const [],
    this.more = false,
    this.capture = false,
    this.captureDate,
    this.fromSearch = false,
    this.fresh = false,
    this.replace = false,
  });

  final R9ComposerKind kind;
  final R9ComposerOrigin origin;
  final DateTime? date;
  final DateTime? start;
  final DateTime? end;
  final bool allDay;
  final String? title;
  final String? notes;
  final String? location;
  final int priority;
  final DateTime? planStart;
  final DateTime? planEnd;
  final DateTime? due;
  final bool dueHasTime;
  final int? calendarId;
  final List<int> tags;
  final String? repeatRule;
  final int? effortMinutes;
  final List<R9DraftSubtask> subtasks;
  final bool more;

  /// R12 §6.8: quick-add entry renders the Draft as L0 capture. It is a
  /// presentation tier on the same Draft, never a second form.
  final bool capture;

  /// The landing date shown read-only in L0; null means unscheduled.
  final DateTime? captureDate;
  final bool fromSearch;

  /// True when the caller means "start over", as opposed to merely reopening.
  final bool fresh;

  /// True only after the user explicitly confirmed "放弃并新建". A fresh entry
  /// on its own still keeps a live draft; this is the one intent that replaces
  /// it. Without this flag the confirmation was a no-op and Search reopened
  /// the old draft the user had just agreed to abandon.
  final bool replace;

  /// The same request, carrying the user's confirmed replacement intent.
  R9ComposerSeed confirmReplace() => R9ComposerSeed(
    kind: kind,
    origin: origin,
    date: date,
    start: start,
    end: end,
    allDay: allDay,
    title: title,
    notes: notes,
    location: location,
    priority: priority,
    planStart: planStart,
    planEnd: planEnd,
    due: due,
    dueHasTime: dueHasTime,
    calendarId: calendarId,
    tags: tags,
    repeatRule: repeatRule,
    effortMinutes: effortMinutes,
    subtasks: subtasks,
    more: more,
    capture: capture,
    captureDate: captureDate,
    fromSearch: fromSearch,
    fresh: fresh,
    replace: true,
  );
}

/// One suggested field the natural-language parse offered.
enum R9SuggestionAction { due, plan, eventTime, repeat, ignore }

class R9Suggestion {
  const R9Suggestion({
    required this.action,
    required this.replace,
    required this.result,
    required this.source,
  });

  final R9SuggestionAction action;

  /// True when applying would overwrite a field the user set by hand, which the
  /// prototype always confirms before writing.
  final bool replace;
  final R9NlpResult result;

  /// The title text this suggestion was computed from. A suggestion is never
  /// applied to newer text it did not parse.
  final String source;
}

class R9ComposerDraft {
  const R9ComposerDraft({
    required this.kind,
    required this.origin,
    this.title = '',
    this.notes = '',
    this.calendarId,
    this.tags = const [],
    this.reminders = const [],
    this.attachments = const [],
    this.priority = 0,
    this.effortMinutes,
    this.subtasks = const [],
    this.appliedTemplateId,
    this.appliedTemplateTitle,
    this.due,
    this.dueHasTime = false,
    this.repeatRule,
    this.planDate,
    this.planStart,
    this.planEnd,
    this.eventStart,
    this.eventEnd,
    this.eventAllDay = false,
    this.location = '',
    this.more = false,
    this.capture = false,
    this.captureResumed = false,
    this.captureDate,
    this.fromSearch = false,
    this.suggestions = const [],
    this.manualDue = false,
    this.manualPlan = false,
    this.manualEventTime = false,
    this.manualCalendar = false,
  });

  final R9ComposerKind kind;
  final R9ComposerOrigin origin;
  final String title;
  final String notes;
  final int? calendarId;
  final List<int> tags;
  final List<DateTime> reminders;
  final List<R9ComposerAttachment> attachments;
  final int priority;

  /// R12 #3: estimated effort and unsaved subtasks carried by the draft.
  final int? effortMinutes;
  final List<R9DraftSubtask> subtasks;

  /// The template this draft was filled from or last saved to, so "Save as
  /// template" can offer to update it. Manual edits keep the binding.
  final int? appliedTemplateId;
  final String? appliedTemplateTitle;

  /// A deadline is a constraint; it is never implied by opening the composer.
  final DateTime? due;
  final bool dueHasTime;
  final String? repeatRule;

  /// A plan is independent from the deadline and only exists when the user (or
  /// a calendar slot) asked for one.
  final DateTime? planDate;
  final DateTime? planStart;
  final DateTime? planEnd;

  final DateTime? eventStart;
  final DateTime? eventEnd;
  final bool eventAllDay;
  final String location;

  final bool more;

  /// R12 §6.8 L0 capture tier. [captureResumed] marks that the entry found a
  /// live draft with content; L0 must not overwrite it and offers「继续编辑」.
  final bool capture;
  final bool captureResumed;
  final DateTime? captureDate;
  final bool fromSearch;
  final List<R9Suggestion> suggestions;
  final bool manualDue;
  final bool manualPlan;
  final bool manualEventTime;
  final bool manualCalendar;

  bool get isTodo => kind == R9ComposerKind.todo;

  /// Any real edit counts — including a calendar, all-day or time change — so
  /// the bar can show a draft dot and closing never silently throws work away.
  /// An untouched L0 capture only carries its landing date ([captureDate] and
  /// the date-only `due` seeded from it); that is not user content, so it must
  /// neither be persisted nor block a new entry.
  bool get hasContent =>
      title.trim().isNotEmpty ||
      notes.trim().isNotEmpty ||
      tags.isNotEmpty ||
      reminders.isNotEmpty ||
      attachments.isNotEmpty ||
      (due != null &&
          !(capture &&
              !dueHasTime &&
              captureDate != null &&
              r9SameDay(due!, captureDate!))) ||
      planStart != null ||
      priority > 0 ||
      effortMinutes != null ||
      subtasks.isNotEmpty ||
      repeatRule != null ||
      location.trim().isNotEmpty ||
      manualCalendar ||
      manualEventTime;

  bool get hasPlan => planStart != null && planEnd != null;

  R9ComposerDraft copyWith({
    R9ComposerKind? kind,
    R9ComposerOrigin? origin,
    String? title,
    String? notes,
    Object? calendarId = _unset,
    List<int>? tags,
    List<DateTime>? reminders,
    List<R9ComposerAttachment>? attachments,
    int? priority,
    Object? effortMinutes = _unset,
    List<R9DraftSubtask>? subtasks,
    Object? appliedTemplateId = _unset,
    Object? appliedTemplateTitle = _unset,
    Object? due = _unset,
    bool? dueHasTime,
    Object? repeatRule = _unset,
    Object? planDate = _unset,
    Object? planStart = _unset,
    Object? planEnd = _unset,
    Object? eventStart = _unset,
    Object? eventEnd = _unset,
    bool? eventAllDay,
    String? location,
    bool? more,
    bool? capture,
    bool? captureResumed,
    Object? captureDate = _unset,
    bool? fromSearch,
    List<R9Suggestion>? suggestions,
    bool? manualDue,
    bool? manualPlan,
    bool? manualEventTime,
    bool? manualCalendar,
  }) {
    return R9ComposerDraft(
      kind: kind ?? this.kind,
      origin: origin ?? this.origin,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      calendarId: identical(calendarId, _unset)
          ? this.calendarId
          : calendarId as int?,
      tags: tags ?? this.tags,
      reminders: reminders ?? this.reminders,
      attachments: attachments ?? this.attachments,
      priority: priority ?? this.priority,
      effortMinutes: identical(effortMinutes, _unset)
          ? this.effortMinutes
          : effortMinutes as int?,
      subtasks: subtasks ?? this.subtasks,
      appliedTemplateId: identical(appliedTemplateId, _unset)
          ? this.appliedTemplateId
          : appliedTemplateId as int?,
      appliedTemplateTitle: identical(appliedTemplateTitle, _unset)
          ? this.appliedTemplateTitle
          : appliedTemplateTitle as String?,
      due: identical(due, _unset) ? this.due : due as DateTime?,
      dueHasTime: dueHasTime ?? this.dueHasTime,
      repeatRule: identical(repeatRule, _unset)
          ? this.repeatRule
          : repeatRule as String?,
      planDate: identical(planDate, _unset)
          ? this.planDate
          : planDate as DateTime?,
      planStart: identical(planStart, _unset)
          ? this.planStart
          : planStart as DateTime?,
      planEnd: identical(planEnd, _unset) ? this.planEnd : planEnd as DateTime?,
      eventStart: identical(eventStart, _unset)
          ? this.eventStart
          : eventStart as DateTime?,
      eventEnd: identical(eventEnd, _unset)
          ? this.eventEnd
          : eventEnd as DateTime?,
      eventAllDay: eventAllDay ?? this.eventAllDay,
      location: location ?? this.location,
      more: more ?? this.more,
      capture: capture ?? this.capture,
      captureResumed: captureResumed ?? this.captureResumed,
      captureDate: identical(captureDate, _unset)
          ? this.captureDate
          : captureDate as DateTime?,
      fromSearch: fromSearch ?? this.fromSearch,
      suggestions: suggestions ?? this.suggestions,
      manualDue: manualDue ?? this.manualDue,
      manualPlan: manualPlan ?? this.manualPlan,
      manualEventTime: manualEventTime ?? this.manualEventTime,
      manualCalendar: manualCalendar ?? this.manualCalendar,
    );
  }
}

const Object _unset = Object();

/// One unsaved subtask in the composer draft (R12 #3).
class R9DraftSubtask {
  const R9DraftSubtask({
    required this.title,
    this.priority = 0,
    this.effortMinutes,
  });

  final String title;
  final int priority;
  final int? effortMinutes;

  R9DraftSubtask copyWith({
    String? title,
    int? priority,
    Object? effortMinutes = _unset,
  }) => R9DraftSubtask(
    title: title ?? this.title,
    priority: priority ?? this.priority,
    effortMinutes: identical(effortMinutes, _unset)
        ? this.effortMinutes
        : effortMinutes as int?,
  );
}

/// A file the user attached but has not written yet.
class R9ComposerAttachment {
  const R9ComposerAttachment({
    required this.fileName,
    this.mimeType,
    this.fileSize = 0,
    this.bytes,
    this.sourcePath,
  });

  final String fileName;
  final String? mimeType;
  final int fileSize;
  final List<int>? bytes;
  final String? sourcePath;
}

class R9ComposerNotifier extends Notifier<R9ComposerDraft?> {
  int _persistEpoch = 0;

  @override
  R9ComposerDraft? build() {
    // Restore asynchronously: `build` must stay synchronous, and the composer
    // surface stays closed (r9ComposerOpenProvider == false) until the user
    // chooses to continue the minimized draft.
    unawaited(_restore());
    return null;
  }

  static bool get _hasBinding {
    try {
      // Accessing `instance` throws when no Flutter binding has been
      // initialized (for example pure unit tests).
      ServicesBinding.instance;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _restore() async {
    if (!_hasBinding) return;
    final epoch = _persistEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(r9ComposerDraftPrefKey);
      if (raw == null || epoch != _persistEpoch) return;
      final restored = _draftFromJson(jsonDecode(raw));
      if (restored != null &&
          restored.hasContent &&
          state == null &&
          epoch == _persistEpoch) {
        state = restored;
      }
    } catch (error, stack) {
      debugPrint('R9 composer draft restore failed: $error\n$stack');
    }
  }

  void _persist() {
    final draft = state;
    final epoch = ++_persistEpoch;
    if (draft == null || !draft.hasContent) {
      unawaited(_clearPersisted());
      return;
    }
    if (!_hasBinding) return;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (epoch != _persistEpoch) return;
        await prefs.setString(
          r9ComposerDraftPrefKey,
          jsonEncode(_draftToJson(draft)),
        );
      } catch (error) {
        debugPrint('R9 composer draft save failed: $error');
      }
    }());
  }

  Future<void> _clearPersisted() async {
    if (!_hasBinding) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(r9ComposerDraftPrefKey);
    } catch (error) {
      debugPrint('R9 composer draft clear failed: $error');
    }
  }

  static Map<String, Object?> _draftToJson(R9ComposerDraft d) => {
    'kind': d.kind.name,
    'origin': d.origin.name,
    'title': d.title,
    'notes': d.notes,
    'calendarId': d.calendarId,
    'tags': d.tags,
    'reminders': [for (final value in d.reminders) value.toIso8601String()],
    'priority': d.priority,
    'effortMinutes': d.effortMinutes,
    'subtasks': [
      for (final item in d.subtasks)
        {
          'title': item.title,
          'priority': item.priority,
          'effortMinutes': item.effortMinutes,
        },
    ],
    'appliedTemplateId': d.appliedTemplateId,
    'appliedTemplateTitle': d.appliedTemplateTitle,
    'due': d.due?.toIso8601String(),
    'dueHasTime': d.dueHasTime,
    'repeatRule': d.repeatRule,
    'planDate': d.planDate?.toIso8601String(),
    'planStart': d.planStart?.toIso8601String(),
    'planEnd': d.planEnd?.toIso8601String(),
    'eventStart': d.eventStart?.toIso8601String(),
    'eventEnd': d.eventEnd?.toIso8601String(),
    'eventAllDay': d.eventAllDay,
    'location': d.location,
    'more': d.more,
    'manualDue': d.manualDue,
    'manualPlan': d.manualPlan,
    'manualEventTime': d.manualEventTime,
    'manualCalendar': d.manualCalendar,
  };

  static R9ComposerDraft? _draftFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    R9ComposerKind? kind;
    for (final item in R9ComposerKind.values) {
      if (item.name == raw['kind']) kind = item;
    }
    if (kind == null) return null;
    R9ComposerOrigin? origin;
    for (final item in R9ComposerOrigin.values) {
      if (item.name == raw['origin']) origin = item;
    }
    DateTime? date(Object? value) =>
        value is String ? DateTime.tryParse(value) : null;
    int? integer(Object? value) => value is int
        ? value
        : value is num
        ? value.toInt()
        : null;
    String? text(Object? value) => value is String ? value : null;
    bool flag(Object? value) => value == true;
    List<int> ints(Object? value) => value is List
        ? value.whereType<num>().map((e) => e.toInt()).toList()
        : const [];
    List<DateTime> dates(Object? value) => value is List
        ? value
              .whereType<String>()
              .map(DateTime.tryParse)
              .whereType<DateTime>()
              .toList()
        : const [];
    final subtasks = <R9DraftSubtask>[];
    if (raw['subtasks'] is List) {
      for (final item in raw['subtasks'] as List) {
        if (item is Map<String, dynamic>) {
          final title = text(item['title']);
          if (title != null) {
            subtasks.add(
              R9DraftSubtask(
                title: title,
                priority: integer(item['priority']) ?? 0,
                effortMinutes: integer(item['effortMinutes']),
              ),
            );
          }
        }
      }
    }
    return R9ComposerDraft(
      kind: kind,
      origin: origin ?? R9ComposerOrigin.today,
      title: text(raw['title']) ?? '',
      notes: text(raw['notes']) ?? '',
      calendarId: integer(raw['calendarId']),
      tags: ints(raw['tags']),
      reminders: dates(raw['reminders']),
      priority: integer(raw['priority']) ?? 0,
      effortMinutes: integer(raw['effortMinutes']),
      subtasks: subtasks,
      appliedTemplateId: integer(raw['appliedTemplateId']),
      appliedTemplateTitle: text(raw['appliedTemplateTitle']),
      due: date(raw['due']),
      dueHasTime: flag(raw['dueHasTime']),
      repeatRule: text(raw['repeatRule']),
      planDate: date(raw['planDate']),
      planStart: date(raw['planStart']),
      planEnd: date(raw['planEnd']),
      eventStart: date(raw['eventStart']),
      eventEnd: date(raw['eventEnd']),
      eventAllDay: flag(raw['eventAllDay']),
      location: text(raw['location']) ?? '',
      more: flag(raw['more']),
      manualDue: flag(raw['manualDue']),
      manualPlan: flag(raw['manualPlan']),
      manualEventTime: flag(raw['manualEventTime']),
      manualCalendar: flag(raw['manualCalendar']),
    );
  }

  R9ComposerDraft _seed(R9ComposerSeed seed, {DateTime? now}) {
    now ??= DateTime.now();
    final today = r9Day(now);
    final date = r9Day(seed.date ?? today);
    final minutes = now.hour * 60 + now.minute;
    // Round up to the next half hour by advancing a real wall-clock instant.
    // `((minutes + 29) ~/ 30) * 30 % (24*60)` wrapped 23:45 back to 00:00 of
    // the *same* day — a start in the past and an event that looked like it
    // was created yesterday. Adding the minutes to today's midnight carries
    // the overflow into tomorrow, which is the honest "next half hour".
    final rounded = ((minutes + 29) ~/ 30) * 30;
    final nextHalfHour = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(Duration(minutes: rounded));
    // SPEC §6.1: a composer opened on today proposes the next half hour; on
    // another date it proposes a plain 09:00–10:00 block instead of dragging
    // the current wall clock onto that day.
    final start =
        seed.start ??
        (r9SameDay(date, today)
            ? nextHalfHour
            : DateTime(date.year, date.month, date.day, 9));
    final end =
        seed.end ??
        (seed.allDay
            ? r9AddDays(r9Day(start), 1)
            : start.add(const Duration(hours: 1)));
    // A deep link's all-day `end` names the last *visible* day; the draft and
    // the database store the exclusive midnight after it. Normalise at this
    // boundary, where the external shape is known, so the event-time picker's
    // already-exclusive end is never shifted a second time.
    final normalizedEnd = seed.allDay && seed.end != null
        ? r9AddDays(r9Day(seed.end!), 1)
        : end;
    return R9ComposerDraft(
      kind: seed.kind,
      origin: seed.origin,
      title: seed.title ?? '',
      notes: seed.notes ?? '',
      location: seed.location ?? '',
      calendarId: seed.calendarId,
      priority: seed.priority,
      effortMinutes: seed.effortMinutes,
      subtasks: seed.subtasks,
      due: seed.due,
      dueHasTime: seed.dueHasTime,
      planDate: seed.planStart != null ? r9Day(seed.planStart!) : null,
      planStart: seed.planStart,
      planEnd: seed.planEnd,
      eventStart: start,
      eventEnd: normalizedEnd,
      eventAllDay: seed.allDay,
      tags: seed.tags,
      repeatRule: seed.repeatRule,
      more: seed.more,
      capture: seed.capture,
      captureResumed: false,
      captureDate: seed.captureDate,
      fromSearch: seed.fromSearch,
      manualDue: seed.due != null,
      manualPlan: seed.planStart != null,
    );
  }

  /// Opens a fresh draft, or continues the existing one.
  ///
  /// Three intents are distinct: reopening continues, a fresh entry requests a
  /// new object but never silently throws a live draft away, and [replace]
  /// is the caller acting on the user's explicit "discard and start over".
  void open(R9ComposerSeed seed, {DateTime? now}) {
    if (state == null) {
      // The async restore may still be in flight; do not overwrite a draft
      // recovered from disk with a fresh empty seed.
      unawaited(_restore());
    }
    final existing = state;
    if (existing != null && seed.replace) {
      state = _seed(seed, now: now);
      // The confirmed discard must also drop the old snapshot on disk: `_persist`
      // clears it whenever the replacement draft has no content.
      _persist();
      return;
    }
    // R12 §6.8: capture never replaces a live draft, even if the caller
    // marked it fresh. It resumes instead and shows the continue-draft entry.
    final wantsFresh = seed.fresh && !seed.capture;
    if (existing != null && wantsFresh && existing.hasContent) return;
    if (existing != null && !wantsFresh) {
      final hadContent = existing.hasContent;
      if (!hadContent) {
        // An untouched empty draft (including an L0 capture carrying only its
        // landing date) has no user edits to preserve, so any new entry — same
        // kind or not — starts cleanly from its own seed instead of keeping
        // stale dates or dropping the new seed's fields.
        state = _seed(seed, now: now);
        _persist();
        return;
      }
      var next = existing.copyWith(origin: seed.origin);
      if (seed.title != null && next.title.isEmpty) {
        next = next.copyWith(title: seed.title, suggestions: const []);
      }
      if ((seed.location ?? '').isNotEmpty && next.location.isEmpty) {
        next = next.copyWith(location: seed.location);
      }
      if (seed.calendarId != null && !next.manualCalendar) {
        next = next.copyWith(calendarId: seed.calendarId);
      }
      // A calendar slot only fills a draft that is still empty: it must never
      // overwrite an interval the user already set.
      if (seed.planStart != null && !hadContent && !next.hasPlan) {
        next = next.copyWith(
          planDate: r9Day(seed.planStart!),
          planStart: seed.planStart,
          planEnd: seed.planEnd,
          manualPlan: true,
        );
      }
      if (seed.more && !next.more) {
        next = next.copyWith(more: true);
      }
      if (seed.capture) {
        next = next.copyWith(
          capture: true,
          captureResumed: hadContent,
          captureDate: seed.captureDate,
        );
        if (!hadContent) {
          if (next.due == null && seed.due != null) {
            next = next.copyWith(
              due: seed.due,
              dueHasTime: seed.dueHasTime,
              manualDue: true,
            );
          }
          if (next.priority == 0 && seed.priority > 0) {
            next = next.copyWith(priority: seed.priority);
          }
          if (next.tags.isEmpty && seed.tags.isNotEmpty) {
            next = next.copyWith(tags: seed.tags);
          }
          if (next.repeatRule == null && seed.repeatRule != null) {
            next = next.copyWith(repeatRule: seed.repeatRule);
          }
          if (next.notes.isEmpty && (seed.notes ?? '').isNotEmpty) {
            next = next.copyWith(notes: seed.notes);
          }
        }
      } else if (next.capture ||
          next.captureResumed ||
          next.captureDate != null) {
        next = next.copyWith(
          capture: false,
          captureResumed: false,
          captureDate: null,
        );
      }
      if (next.suggestions.any((item) => item.source != next.title)) {
        next = next.copyWith(suggestions: const []);
      }
      state = next;
      _persist();
      return;
    }
    state = _seed(seed, now: now);
    _persist();
  }

  void close() {
    _persistEpoch++;
    state = null;
    unawaited(_clearPersisted());
  }

  void update(R9ComposerDraft Function(R9ComposerDraft draft) change) {
    final current = state;
    if (current == null) return;
    state = change(current);
    _persist();
  }

  /// R12 #3: applies a to-do template to the live draft.
  ///
  /// Only title, notes, priority, effortMinutes, calendar, tags and subtasks
  /// are written. Due date, plan, reminders, repeat, attachments, location and
  /// event times are never touched. A null [calendarId] leaves the draft's
  /// calendar alone.
  void applyTemplate({
    required String title,
    String? notes,
    required int priority,
    int? effortMinutes,
    required int? calendarId,
    required List<int> tagIds,
    required List<R9DraftSubtask> subtasks,
    required int templateId,
    required String templateTitle,
  }) {
    final current = state;
    if (current == null || !current.isTodo) return;
    state = current.copyWith(
      title: title,
      notes: notes ?? '',
      priority: priority,
      effortMinutes: effortMinutes,
      calendarId: calendarId ?? current.calendarId,
      manualCalendar: calendarId != null ? true : current.manualCalendar,
      tags: List.unmodifiable(tagIds),
      subtasks: List.unmodifiable(subtasks),
      appliedTemplateId: templateId,
      appliedTemplateTitle: templateTitle,
      suggestions: const [],
    );
    _persist();
  }

  /// Drops the template binding without changing any draft field.
  void clearAppliedTemplate() {
    final current = state;
    if (current == null) return;
    state = current.copyWith(
      appliedTemplateId: null,
      appliedTemplateTitle: null,
    );
    _persist();
  }

  void setTitle(String title) {
    final current = state;
    if (current == null) return;
    state = current.copyWith(
      title: title,
      suggestions: _suggestionsFor(current.copyWith(title: title)),
    );
    _persist();
  }

  void setKind(R9ComposerKind kind) {
    final current = state;
    if (current == null || current.kind == kind) return;
    final next = current.copyWith(kind: kind);
    state = next.copyWith(suggestions: _suggestionsFor(next));
    _persist();
  }

  /// Recompute suggestions after a manual field change, so a chip that would
  /// overwrite the new value is offered as an explicit replace.
  void refreshSuggestions() {
    final current = state;
    if (current == null) return;
    state = current.copyWith(suggestions: _suggestionsFor(current));
    _persist();
  }

  void applySuggestion(R9Suggestion suggestion) {
    final current = state;
    if (current == null) return;
    // A chip acts on the text it was computed from; if the title moved on,
    // recompute first rather than applying a stale parse.
    if (suggestion.source != current.title) {
      final fresh = _suggestionsFor(current);
      final match = fresh.where((item) => _sameSuggestion(item, suggestion));
      if (match.isEmpty) {
        state = current.copyWith(suggestions: fresh);
        _persist();
        return;
      }
      return applySuggestion(match.first);
    }
    final nlp = suggestion.result;
    final date = nlp.date ?? r9Day(DateTime.now());
    final at = nlp.hasTime
        ? DateTime(date.year, date.month, date.day, nlp.hour!, nlp.minute ?? 0)
        : date;
    // Applying one reading keeps the other independent hints (a repeat word
    // beside a date, or a date beside a repeat), so the user can apply both
    // without retyping; the applied action's own chips leave.
    final remaining = [
      for (final item in current.suggestions)
        if (item.action == R9SuggestionAction.repeat &&
            suggestion.action != R9SuggestionAction.repeat &&
            suggestion.action != R9SuggestionAction.ignore)
          item,
    ];
    final momentRemaining = [
      for (final item in current.suggestions)
        if (item.action != R9SuggestionAction.repeat &&
            item.action != R9SuggestionAction.ignore)
          item,
    ];
    switch (suggestion.action) {
      case R9SuggestionAction.due:
        state = current.copyWith(
          due: at,
          dueHasTime: nlp.hasTime,
          manualDue: true,
          suggestions: remaining,
        );
        _persist();
      case R9SuggestionAction.plan:
        state = current.copyWith(
          planDate: date,
          planStart: nlp.hasTime ? at : null,
          planEnd: nlp.hasTime ? at.add(const Duration(hours: 1)) : null,
          manualPlan: true,
          suggestions: remaining,
        );
        _persist();
      case R9SuggestionAction.eventTime:
        state = current.copyWith(
          eventStart: at,
          eventEnd: at.add(const Duration(hours: 1)),
          eventAllDay: false,
          manualEventTime: true,
          suggestions: remaining,
        );
        _persist();
      case R9SuggestionAction.repeat:
        state = current.copyWith(
          repeatRule: nlp.repeatRule,
          suggestions: momentRemaining,
        );
        _persist();
      case R9SuggestionAction.ignore:
        state = current.copyWith(suggestions: const []);
        _persist();
    }
  }

  /// Whether two suggestions point at the same reading (the same action on the
  /// same date, clock and repeat), so an alternative date chip is never
  /// mistaken for the primary one.
  bool _sameSuggestion(R9Suggestion left, R9Suggestion right) {
    if (left.action != right.action) return false;
    final a = left.result;
    final b = right.result;
    return a.date == b.date &&
        a.hour == b.hour &&
        a.minute == b.minute &&
        a.repeatRule == b.repeatRule;
  }

  void dismissSuggestions() {
    final current = state;
    if (current == null) return;
    state = current.copyWith(suggestions: const []);
    _persist();
  }

  List<R9Suggestion> _suggestionsFor(R9ComposerDraft draft) {
    if (draft.title.trim().isEmpty) return const [];
    final nlp = parseR9Nlp(
      draft.title,
      base: r9Day(DateTime.now()),
      forEvent: draft.kind == R9ComposerKind.event,
    );
    if (nlp == null) return const [];
    if (!nlp.isUsable) {
      // Report an impossible date/clock/repeat instead of hiding it.
      return [
        R9Suggestion(
          action: R9SuggestionAction.ignore,
          replace: false,
          result: nlp,
          source: draft.title,
        ),
      ];
    }
    // A day derived only from a repeat word ("每天") is not a stated deadline;
    // the repeat chip is the suggestion. A stated clock still offers a moment.
    final hasMoment = nlp.hasTime || (nlp.hasDate && !nlp.dateFromRepeat);
    final readings = [nlp, ...nlp.alternatives];
    final suggestions = <R9Suggestion>[];
    if (draft.kind == R9ComposerKind.event) {
      if (hasMoment) {
        for (final reading in readings) {
          suggestions.add(
            R9Suggestion(
              action: R9SuggestionAction.eventTime,
              replace: draft.manualEventTime || draft.eventAllDay,
              result: reading,
              source: draft.title,
            ),
          );
        }
      }
    } else if (hasMoment) {
      for (final reading in readings) {
        suggestions.add(
          R9Suggestion(
            action: R9SuggestionAction.due,
            replace: draft.manualDue || draft.due != null,
            result: reading,
            source: draft.title,
          ),
        );
        suggestions.add(
          R9Suggestion(
            action: R9SuggestionAction.plan,
            replace: draft.manualPlan || draft.hasPlan,
            result: reading,
            source: draft.title,
          ),
        );
      }
    }
    // Event series only expand standard RRULEs (the rrule package); localized
    // kinds such as statutory workdays are a to-do series feature.
    final repeatSupported =
        draft.kind != R9ComposerKind.event ||
        !(nlp.repeatRule ?? '').contains('X-DS-KIND');
    if (nlp.hasRepeat && repeatSupported) {
      suggestions.add(
        R9Suggestion(
          action: R9SuggestionAction.repeat,
          replace: draft.repeatRule != null,
          result: nlp,
          source: draft.title,
        ),
      );
    }
    if (suggestions.isEmpty) return const [];
    suggestions.add(
      R9Suggestion(
        action: R9SuggestionAction.ignore,
        replace: false,
        result: nlp,
        source: draft.title,
      ),
    );
    return suggestions;
  }
}

final r9ComposerProvider =
    NotifierProvider<R9ComposerNotifier, R9ComposerDraft?>(
      R9ComposerNotifier.new,
    );

/// Whether the composer surface is expanded. The draft itself outlives this
/// flag: minimizing hides the card and the bar offers "continue draft".
final r9ComposerOpenProvider = StateProvider<bool>((ref) => false);

/// Opens the composer and expands its surface. The draft survives minimizing,
/// so this is also "continue draft".
void openR9Composer(WidgetRef ref, R9ComposerSeed seed) {
  ref.read(r9ComposerProvider.notifier).open(seed);
  ref.read(r9ComposerOpenProvider.notifier).state = true;
  final workspace = ref.read(r9WorkspaceProvider.notifier);
  workspace.closeOverlay();
}

/// Opens the L0 capture surface on the same single Draft.
void openR9Capture(WidgetRef ref, R9ComposerSeed seed) {
  openR9Composer(ref, seed);
}

/// Tracks a Settings section opened directly from the live composer (for
/// example "Manage templates") so leaving that screen restores the composer
/// draft regardless of whether the user tapped Back, 返回工作区, or Escape.
class R9ComposerReturnSectionNotifier extends Notifier<String?> {
  bool _disposed = false;

  @override
  String? build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    ref.listen<R9Workspace>(r9WorkspaceProvider, (previous, next) {
      final section = state;
      if (section == null) return;
      final wasOrigin =
          previous?.overlay == R9Overlay.settings &&
          previous?.settingsSection == section;
      if (wasOrigin &&
          next.overlay == R9Overlay.settings &&
          next.settingsSection != section) {
        state = null;
        return;
      }
      if (wasOrigin &&
          next.overlay != R9Overlay.settings &&
          next.overlay != R9Overlay.none) {
        state = null;
        return;
      }
      if (previous?.overlay == R9Overlay.settings &&
          next.overlay == R9Overlay.none) {
        state = null;
        if (next.hasDetail || next.view == R9View.me) return;
        Future.microtask(() {
          if (_disposed) return;
          final ws = ref.read(r9WorkspaceProvider);
          if (ref.read(r9ComposerProvider) != null &&
              ws.overlay == R9Overlay.none &&
              !ws.hasDetail &&
              ws.view != R9View.me) {
            ref.read(r9ComposerOpenProvider.notifier).state = true;
          }
        });
      }
    });
    return null;
  }

  void mark(String settingsSection) => state = settingsSection;
  void clear() => state = null;
}

final r9ComposerReturnSectionProvider =
    NotifierProvider<R9ComposerReturnSectionNotifier, String?>(
      R9ComposerReturnSectionNotifier.new,
    );

/// R12 §6.8 L0 cancel: a resumed live draft or a capture draft with user
/// content survives (minimized); an untouched empty capture draft is discarded.
/// Either way the surface closes.
void cancelR9Capture(WidgetRef ref) => cancelR9CaptureWith(ref.read);

/// Same as [cancelR9Capture] for callers that only hold a provider `read`
/// (for example the desktop capture-mode notifier).
void cancelR9CaptureWith(R9ProviderRead read) {
  if (!read(r9ComposerOpenProvider)) return;
  final draft = read(r9ComposerProvider);
  if (draft != null && (draft.captureResumed || draft.hasContent)) {
    read(r9ComposerProvider.notifier).update(
      (d) =>
          d.copyWith(capture: false, captureResumed: false, captureDate: null),
    );
  } else {
    read(r9ComposerProvider.notifier).close();
  }
  read(r9ComposerOpenProvider.notifier).state = false;
}

typedef R9ProviderRead = T Function<T>(ProviderListenable<T> provider);

R9ComposerOrigin r9ComposerOriginFor(R9View view) => switch (view) {
  R9View.today => R9ComposerOrigin.today,
  R9View.todo => R9ComposerOrigin.todo,
  R9View.calendar => R9ComposerOrigin.calendar,
  R9View.me => R9ComposerOrigin.today,
};
