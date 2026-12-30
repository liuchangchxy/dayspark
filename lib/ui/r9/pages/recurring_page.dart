import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/models/calendar_event_adapter.dart';
import '../../../domain/providers/database_provider.dart';
import '../../../domain/providers/recurring_provider.dart';
import '../../../domain/providers/spaces_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/services/recurring_overview.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../../../l10n/r9_recurring_strings.dart';
import '../data.dart';
import '../feedback.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import 'editors.dart';

/// Unified management page for every repeating to-do and event.
///
/// Opened from the Me hub. Each row shows the frequency, the next pending
/// occurrence and the end condition; active rows can be paused, resumed,
/// ended or opened in the normal editor. Pausing a repeating to-do writes the
/// existing CANCELLED status through [TodoWriter.updateTodo]; ending reuses
/// [TodoSeriesWriter.endSeries] for to-dos and cuts the rule for events.
class R9RecurringPage extends ConsumerStatefulWidget {
  const R9RecurringPage({super.key, this.embedded = false});

  /// True when rendered inside the desktop Settings right pane, where the
  /// Settings column already owns navigation and back.
  final bool embedded;

  @override
  ConsumerState<R9RecurringPage> createState() => _R9RecurringPageState();
}

class _R9RecurringPageState extends ConsumerState<R9RecurringPage> {
  final _scroll = ScrollController();
  bool _selecting = false;
  bool _busy = false;
  final Set<String> _selected = <String>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Evaluates "next occurrence" in five-minute buckets so the shell's 30s
  /// clock does not resubscribe the overview stream on every tick.
  DateTime _bucket(DateTime now) => DateTime(
    now.year,
    now.month,
    now.day,
    now.hour,
    (now.minute ~/ 5) * 5,
  );

  void _showSnack(String message) {
    ScaffoldMessenger.maybeOf(
      context,
    )?.showR9SnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String action,
  }) async {
    final l = R9EditorStrings.of(context);
    final result = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _pauseOrResume(
    RecurringSeriesItem item, {
    required bool paused,
  }) async {
    if (_busy) return;
    final s = R9RecurringStrings(Localizations.localeOf(context));
    setState(() => _busy = true);
    try {
      await ref.read(setTodoSeriesPausedProvider)(
        todoId: item.id,
        paused: paused,
      );
      if (!mounted) return;
      _showSnack(paused ? s.pausedOne : s.resumedOne);
    } catch (error) {
      debugPrint('r9 recurring: pause/resume failed: $error');
      if (mounted) _showSnack(s.actionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endItem(RecurringSeriesItem item) async {
    if (_busy) return;
    final s = R9RecurringStrings(Localizations.localeOf(context));
    final ok = await _confirm(
      title: item.kind == RecurringKind.todo ? s.endTodoTitle : s.endEventTitle,
      body: item.kind == RecurringKind.todo ? s.endTodoBody : s.endEventBody,
      action: s.confirmEnd,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      final bool deleted;
      if (item.kind == RecurringKind.todo) {
        final outcome = await ref.read(endTodoSeriesProvider)(todoId: item.id);
        deleted = outcome.deleted;
      } else {
        deleted = await ref.read(endEventSeriesProvider)(eventId: item.id);
      }
      if (!mounted) return;
      _showSnack(deleted ? s.endedDeleted : s.endedKept);
    } catch (error) {
      debugPrint('r9 recurring: end failed: $error');
      if (mounted) _showSnack(s.actionFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runBatch(
    RecurringOverview overview,
    RecurringAction action,
  ) async {
    if (_busy) return;
    final selected = overview.items
        .where((item) => item.isSelectable && _selected.contains(item.key))
        .toList();
    if (selected.isEmpty) return;
    final s = R9RecurringStrings(Localizations.localeOf(context));
    if (action == RecurringAction.end) {
      final ok = await _confirm(
        title: s.batchEndTitle(selected.length),
        body: s.batchEndBody,
        action: s.confirmEnd,
      );
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final outcome = await ref.read(batchRecurringActionProvider)(
        items: selected,
        action: action,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _selected
          ..clear()
          ..addAll(outcome.failedKeys);
        if (outcome.failedKeys.isEmpty) _selecting = false;
      });
      final String message;
      if (outcome.hasFailures) {
        message = s.partialFailed(outcome.succeeded, outcome.failed);
      } else {
        message = switch (action) {
          RecurringAction.pause => s.pausedCount(outcome.succeeded),
          RecurringAction.resume => s.resumedCount(outcome.succeeded),
          RecurringAction.end => s.endedCount(outcome.succeeded, outcome.deleted),
        };
      }
      _showSnack(message);
    } catch (error) {
      debugPrint('r9 recurring: batch failed: $error');
      if (mounted) {
        setState(() => _busy = false);
        _showSnack(s.actionFailed);
      }
    }
  }

  void _openDetail(RecurringSeriesItem item) {
    final workspace = ref.read(r9WorkspaceProvider.notifier);
    final returnOverlay = widget.embedded
        ? R9Overlay.settings
        : R9Overlay.recurring;
    if (item.kind == RecurringKind.todo) {
      workspace.openTodo(item.id, returnOverlay: returnOverlay);
    } else {
      workspace.openEvent(item.id, returnOverlay: returnOverlay);
    }
  }

  Future<void> _editItem(RecurringSeriesItem item) async {
    if (_busy) return;
    final db = ref.read(databaseProvider);
    if (item.kind == RecurringKind.todo) {
      final todo = await (db.select(
        db.todos,
      )..where((row) => row.id.equals(item.id))).getSingleOrNull();
      if (todo == null || !mounted) return;
      await showTodoEditor(context, ref, todo: todo);
    } else {
      final event = await (db.select(
        db.events,
      )..where((row) => row.id.equals(item.id))).getSingleOrNull();
      if (event == null || !mounted) return;
      await showEventEditor(
        context,
        ref,
        event: CalendaEventAdapter.fromDrift(event),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final l = R9EditorStrings.of(context);
    final s = R9RecurringStrings(Localizations.localeOf(context));
    final clock = ref.watch(r9ClockProvider);
    final now = _bucket(clock);
    final async = ref.watch(recurringOverviewProvider(now));
    final overview = async.valueOrNull ?? RecurringOverview.empty;
    final calendars = ref.watch(r9CalendarsProvider);
    final spaces = ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    final selectableKeys = {
      for (final item in overview.items)
        if (item.isSelectable) item.key,
    };
    final selectedKeys = _selected.intersection(selectableKeys);

    final back = R9IconButton(
      icon: Icons.arrow_back,
      iconSize: 18,
      tooltip: R9EditorStrings.of(context).back,
      onPressed: () => ref.read(r9WorkspaceProvider.notifier).closeOverlay(),
    );
    final title = Text(
      s.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: desktop ? TextAlign.start : TextAlign.center,
      style: desktop
          ? R9Type.meta.copyWith(fontSize: 12.5, color: ds.muted)
          : R9Type.rowTitle.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ds.ink,
            ),
    );
    final selectAction = overview.hasSelectable
        ? R9TextAction(
            label: _selecting ? s.doneSelecting : s.select,
            onPressed: _busy
                ? null
                : () => setState(() {
                    _selecting = !_selecting;
                    if (!_selecting) _selected.clear();
                  }),
          )
        : null;

    final body = Scrollbar(
      controller: _scroll,
      child: ListView(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(
          desktop ? 30 : 16,
          desktop ? 18 : 12,
          desktop ? 30 : 16,
          28,
        ),
        children: [
          Align(
            alignment: widget.embedded
                ? Alignment.topLeft
                : Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.embedded && desktop) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.title,
                            style: R9Type.sectionTitle.copyWith(
                              fontSize: 23,
                              color: ds.ink,
                            ),
                          ),
                        ),
                        if (selectAction != null) selectAction,
                      ],
                    ),
                    const SizedBox(height: 5),
                  ],
                  Text(
                    s.intro,
                    style: R9Type.meta.copyWith(color: ds.muted, height: 1.55),
                  ),
                  if (async.hasError && overview.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        s.loadFailed,
                        style: R9Type.meta.copyWith(color: ds.danger),
                      ),
                    )
                  else if (async.isLoading && overview.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        s.loading,
                        style: R9Type.meta.copyWith(color: ds.muted),
                      ),
                    )
                  else if (overview.isEmpty)
                    R9EmptyState(title: s.emptyTitle, body: s.emptyBody)
                  else ...[
                    ..._section(
                      s.sectionActive,
                      overview.active.toList(),
                      overview,
                      selectedKeys,
                      l,
                      s,
                      now,
                      calendars,
                      spaces,
                    ),
                    ..._section(
                      s.sectionPaused,
                      overview.paused.toList(),
                      overview,
                      selectedKeys,
                      l,
                      s,
                      now,
                      calendars,
                      spaces,
                    ),
                    ..._section(
                      s.sectionReview,
                      overview.needsReview.toList(),
                      overview,
                      selectedKeys,
                      l,
                      s,
                      now,
                      calendars,
                      spaces,
                    ),
                    ..._section(
                      s.sectionEnded,
                      overview.ended.toList(),
                      overview,
                      selectedKeys,
                      l,
                      s,
                      now,
                      calendars,
                      spaces,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );

    final batchBar = _selecting
        ? _BatchBar(
            selectedCount: selectedKeys.length,
            selected: overview.items
                .where((item) => selectedKeys.contains(item.key))
                .toList(),
            busy: _busy,
            embedded: widget.embedded && desktop,
            s: s,
            onPause: () => _runBatch(overview, RecurringAction.pause),
            onResume: () => _runBatch(overview, RecurringAction.resume),
            onEnd: () => _runBatch(overview, RecurringAction.end),
          )
        : null;

    if (widget.embedded && desktop) {
      return Column(
        children: [
          Expanded(child: body),
          if (batchBar != null) batchBar,
        ],
      );
    }

    return Column(
      children: [
        Container(
          height: desktop ? 50 : 52,
          padding: EdgeInsets.symmetric(horizontal: desktop ? 18 : 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: ds.line)),
          ),
          child: desktop
              ? Row(
                  children: [
                    back,
                    const SizedBox(width: 10),
                    Expanded(child: title),
                    if (selectAction != null) selectAction,
                  ],
                )
              : Row(
                  children: [
                    back,
                    Expanded(child: Center(child: title)),
                    SizedBox(
                      width: 88,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: selectAction,
                      ),
                    ),
                  ],
                ),
        ),
        Expanded(child: body),
        if (batchBar != null) batchBar,
      ],
    );
  }

  List<Widget> _section(
    String label,
    List<RecurringSeriesItem> items,
    RecurringOverview overview,
    Set<String> selectedKeys,
    R9EditorStrings l,
    R9RecurringStrings s,
    DateTime now,
    Map<int, Calendar> calendars,
    List<SpaceRecord> spaces,
  ) {
    if (items.isEmpty) return const [];
    return [
      R9SectionHead(label: label, count: '${items.length}'),
      for (final item in items)
        _RecurringRow(
          key: ValueKey('recurring:${item.key}'),
          item: item,
          now: now,
          calendarName: r9CalendarName(calendars, item.calendarId),
          calendarColor: r9CalendarColor(calendars, item.calendarId, context),
          spaceName: _spaceName(item.spaceSlug, spaces, l),
          l: l,
          s: s,
          selecting: _selecting,
          selected: selectedKeys.contains(item.key),
          busy: _busy,
          onToggleSelect: () => setState(() {
            if (_selected.contains(item.key)) {
              _selected.remove(item.key);
            } else {
              _selected.add(item.key);
            }
          }),
          onOpen: () => _openDetail(item),
          onEdit: () => _editItem(item),
          onPause: () => _pauseOrResume(item, paused: true),
          onResume: () => _pauseOrResume(item, paused: false),
          onEnd: () => _endItem(item),
        ),
    ];
  }

  String? _spaceName(
    String? slug,
    List<SpaceRecord> spaces,
    R9EditorStrings l,
  ) {
    if (slug == null || slug.isEmpty) return null;
    if (slug == 'personal') return l.spacePersonal;
    if (slug == 'shared') return l.spaceShared;
    for (final space in spaces) {
      if (space.slug == slug) return space.name;
    }
    return slug;
  }
}

class _RecurringRow extends StatelessWidget {
  const _RecurringRow({
    super.key,
    required this.item,
    required this.now,
    required this.calendarName,
    required this.calendarColor,
    required this.spaceName,
    required this.l,
    required this.s,
    required this.selecting,
    required this.selected,
    required this.busy,
    required this.onToggleSelect,
    required this.onOpen,
    required this.onEdit,
    required this.onPause,
    required this.onResume,
    required this.onEnd,
  });

  final RecurringSeriesItem item;
  final DateTime now;
  final String calendarName;
  final Color calendarColor;
  final String? spaceName;
  final R9EditorStrings l;
  final R9RecurringStrings s;
  final bool selecting;
  final bool selected;
  final bool busy;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onEnd;

  bool get _needsReview =>
      item.status == RecurringStatus.needsConfirmation ||
      item.status == RecurringStatus.unsupported;

  String _dateText(DateTime value, {required bool withTime}) {
    final date = l.monthDayYear(value);
    if (!withTime) return date;
    return '$date ${l.weekday(value)} ${l.clock(value)}';
  }

  String get _frequencyText {
    if (_needsReview) return '${s.rawRuleLabel}: ${item.rawRule}';
    return l.repeatSummary(_withoutBound(item.rawRule));
  }

  static String _withoutBound(String raw) {
    final trimmed = raw.trim();
    final prefixed = trimmed.toUpperCase().startsWith('RRULE:');
    final body = prefixed ? trimmed.substring(6) : trimmed;
    final kept = body
        .split(';')
        .where((part) {
          final upper = part.trim().toUpperCase();
          return upper.isNotEmpty &&
              !upper.startsWith('COUNT=') &&
              !upper.startsWith('UNTIL=');
        })
        .join(';');
    return prefixed ? 'RRULE:$kept' : kept;
  }

  String get _nextText {
    final next = item.nextOccurrence;
    if (next == null) return s.noNext;
    return _dateText(next, withTime: item.nextHasTime);
  }

  String get _endText {
    final condition = item.endCondition;
    switch (condition.kind) {
      case RecurringEndKind.never:
        return s.endNever;
      case RecurringEndKind.unknown:
        return s.endUnknown;
      case RecurringEndKind.count:
        return s.endCount(condition.count ?? 0);
      case RecurringEndKind.until:
        final until = condition.until;
        if (until == null) return s.endUnknown;
        final withTime =
            until.hour != 0 || until.minute != 0 || until.second != 0;
        return s.endUntil(_dateText(until, withTime: withTime));
    }
  }

  String? get _statusLabel => switch (item.status) {
    RecurringStatus.paused => s.statusPaused,
    RecurringStatus.ended => s.statusEnded,
    RecurringStatus.needsConfirmation => s.statusNeedsConfirmation,
    RecurringStatus.unsupported => s.statusUnsupported,
    RecurringStatus.active => null,
  };

  R9BadgeTone? get _statusTone => switch (item.status) {
    RecurringStatus.paused => R9BadgeTone.plan,
    RecurringStatus.ended => R9BadgeTone.series,
    RecurringStatus.needsConfirmation => R9BadgeTone.due,
    RecurringStatus.unsupported => R9BadgeTone.due,
    RecurringStatus.active => null,
  };

  String? get _reviewNote => switch (item.status) {
    RecurringStatus.needsConfirmation => s.legacyNote,
    RecurringStatus.unsupported => s.unsupportedNote,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final statusLabel = _statusLabel;
    final sourceParts = [
      calendarName,
      if (spaceName != null) spaceName!,
    ];
    final reviewNote = _reviewNote;
    final showCheck = selecting && item.isSelectable;
    final actions = <Widget>[
      if (item.canEdit)
        R9TextAction(label: l.edit, onPressed: busy ? null : onEdit),
      if (item.canPause)
        R9TextAction(label: s.pause, onPressed: busy ? null : onPause),
      if (item.canResume)
        R9TextAction(label: s.resume, onPressed: busy ? null : onResume),
      if (item.canEnd)
        R9TextAction(label: s.endSeries, onPressed: busy ? null : onEnd),
    ];

    return InkWell(
      onTap: showCheck ? onToggleSelect : onOpen,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (selecting)
              showCheck
                  ? R9Check(
                      done: selected,
                      onTap: busy ? null : onToggleSelect,
                      semanticLabel: item.title,
                    )
                  : const SizedBox(width: 44, height: 44),
            if (!selecting) ...[
              SizedBox(
                width: 24,
                height: 24,
                child: Center(
                  child: Icon(
                    item.kind == RecurringKind.todo
                        ? R9Icons.todo
                        : R9Icons.event,
                    size: 15,
                    color: calendarColor,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: R9Type.rowTitle.copyWith(
                              fontSize: 14.5,
                              color: ds.ink,
                            ),
                          ),
                        ),
                        if (statusLabel != null) ...[
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: R9Badge(statusLabel, tone: _statusTone),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _frequencyText,
                      style: R9Type.meta.copyWith(color: ds.ink2),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${s.nextLabel}: $_nextText · ${s.endLabel}: $_endText',
                      style: R9Type.meta.copyWith(
                        fontSize: 11.5,
                        color: ds.muted,
                      ),
                    ),
                    if (sourceParts.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        sourceParts.join(' · '),
                        style: R9Type.micro.copyWith(
                          fontSize: 11,
                          color: ds.faint,
                        ),
                      ),
                    ],
                    if (reviewNote != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        reviewNote,
                        style: R9Type.micro.copyWith(
                          fontSize: 11,
                          color: ds.muted,
                          height: 1.5,
                        ),
                      ),
                    ],
                    if (!selecting && actions.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(spacing: 2, children: actions),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BatchBar extends StatelessWidget {
  const _BatchBar({
    required this.selectedCount,
    required this.selected,
    required this.busy,
    this.embedded = false,
    required this.s,
    required this.onPause,
    required this.onResume,
    required this.onEnd,
  });

  final int selectedCount;
  final List<RecurringSeriesItem> selected;
  final bool busy;
  final bool embedded;
  final R9RecurringStrings s;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final hasSelection = selected.isNotEmpty;
    final canPause = hasSelection && selected.every((item) => item.canPause);
    final canResume = hasSelection && selected.every((item) => item.canResume);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(embedded ? 30 : 16, 10, embedded ? 30 : 16, 12),
      decoration: BoxDecoration(
        color: ds.surface,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: Align(
        alignment: embedded ? Alignment.centerLeft : Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                s.selected(selectedCount),
                style: R9Type.meta.copyWith(color: ds.muted),
              ),
              R9Button(
                label: s.pause,
                small: true,
                onPressed: canPause && !busy ? onPause : null,
              ),
              R9Button(
                label: s.resume,
                small: true,
                onPressed: canResume && !busy ? onResume : null,
              ),
              R9Button(
                label: s.endSeries,
                variant: R9ButtonVariant.danger,
                small: true,
                onPressed: hasSelection && !busy ? onEnd : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
