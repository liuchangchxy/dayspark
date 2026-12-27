import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'composer_draft.dart';
import 'draft_conflict.dart';
import 'format.dart';
import 'state.dart';

/// R12 §6.8 clause 11: any field beyond `due` marks a quick-add link as an
/// advanced context, so it opens L1/L2 instead of L0.
const Set<String> r9QuickAddAdvancedKeys = {
  'dueHasTime',
  'priority',
  'tags',
  'notes',
  'location',
  'calendarId',
  'recurring',
  'allDay',
  'start',
  'end',
};

bool r9QuickAddHasAdvancedFields(Map<String, String> query) {
  for (final key in r9QuickAddAdvancedKeys) {
    if (query.containsKey(key)) return true;
  }
  return false;
}

/// Normalises a composer query (widget deep link, `/quick-add`, or in-app
/// navigation) into the single Draft seed.
///
/// - `quickAdd=1` marks the standalone `/quick-add` page.
/// - Todo `date` maps to a date-only `due`; absence means unscheduled.
/// - Quick-add Todo without advanced fields is L0 capture.
/// - Any advanced field opens L2 with every field preserved.
R9ComposerSeed r9ComposerSeedFromQuery(
  Map<String, String> query, {
  bool first = false,
}) {
  final kind = query['composer'] == 'event'
      ? R9ComposerKind.event
      : R9ComposerKind.todo;
  final quickAdd = query['quickAdd'] == '1';
  final advanced = r9QuickAddHasAdvancedFields(query);
  final dateRaw = DateTime.tryParse(query['date'] ?? '');
  final date = dateRaw == null ? null : r9Day(dateRaw);
  final dueRaw = _parseInstant(query['due']);
  final moreRequested = query['more'] == 'true';
  final isTodo = kind == R9ComposerKind.todo;
  final capture = quickAdd && isTodo && !advanced && !moreRequested;
  final due = isTodo
      ? (dueRaw ?? (quickAdd || query.containsKey('date') ? date : null))
      : dueRaw;
  final dueHasTime = query['dueHasTime'] == 'true';
  final repeatRule = query['recurring'] ?? query['rrule'];
  return R9ComposerSeed(
    kind: kind,
    date: date ?? (due == null ? null : r9Day(due)),
    start: _parseInstant(query['start']),
    end: _parseInstant(query['end']),
    allDay: query['allDay'] == 'true',
    title: query['summary'] ?? query['title'],
    notes: query['notes'],
    location: query['location'],
    priority: int.tryParse(query['priority'] ?? '') ?? 0,
    calendarId: int.tryParse(query['calendarId'] ?? ''),
    tags: _parseIds(query['tags']),
    repeatRule: repeatRule,
    due: due,
    dueHasTime: dueHasTime,
    more: advanced || moreRequested,
    capture: capture,
    captureDate: isTodo && capture
        ? (date ?? (due == null ? null : r9Day(due)))
        : null,
    fresh: !capture && (query['fresh'] == 'true' || first),
  );
}

Future<void> r9OpenComposerFromQuery(
  WidgetRef ref,
  Map<String, String> query, {
  required bool first,
}) async {
  final seed = r9ComposerSeedFromQuery(query, first: first);
  if (seed.capture) {
    // R12 §6.8 clause 9: L0 never replaces a live draft; it resumes it.
    openR9Capture(ref, seed);
    return;
  }
  final draft = ref.read(r9ComposerProvider);
  if (draft != null && draft.hasContent) {
    // R9.1 §6.7: an explicit L1/L2 entry must not swallow a non-empty draft.
    final choice = await confirmR9DraftReplacement(ref.context);
    if (!ref.context.mounted) return;
    if (choice == null) return;
    if (choice == R9DraftChoice.keep) {
      if (draft.capture ||
          draft.captureResumed ||
          draft.captureDate != null) {
        ref.read(r9ComposerProvider.notifier).update(
          (d) =>
              d.copyWith(capture: false, captureResumed: false, captureDate: null),
        );
      }
      ref.read(r9ComposerOpenProvider.notifier).state = true;
      ref.read(r9WorkspaceProvider.notifier).closeOverlay();
      return;
    }
    openR9Composer(ref, seed.confirmReplace());
    return;
  }
  openR9Composer(ref, seed);
}

DateTime? _parseInstant(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final iso = DateTime.tryParse(raw);
  if (iso != null) return iso;
  final millis = int.tryParse(raw);
  return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
}

List<int> _parseIds(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  return [
    for (final part in raw.split(','))
      if (int.tryParse(part.trim()) case final id?) id,
  ];
}
