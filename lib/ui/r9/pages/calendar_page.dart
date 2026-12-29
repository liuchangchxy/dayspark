import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/models/calendar_event_adapter.dart';
import '../../../domain/providers/action_projection_provider.dart';
import '../../../domain/providers/calendar_view_provider.dart';
import '../../../domain/providers/database_provider.dart';
import '../../../domain/providers/events_provider.dart';
import '../../../domain/providers/system_calendar_provider.dart';
import '../../../domain/services/system_calendar_service.dart';
import '../../../domain/providers/task_allocations_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/records/todo_occurrence.dart';
import '../../../l10n/r9_calendar_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../ai_entry.dart';
import '../composer_draft.dart';
import '../data.dart';
import '../feedback.dart';
import '../format.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'editors.dart';
import 'pickers/date_pickers.dart';
import 'planning_panel.dart';

const double _hourHeight = 54;
const double _mobileGutter = 52;
const double _agendaTimeWidth = 46;

/// The rebuilt R9.1 calendar: Month / Week / Day over real events, plans and
/// deadlines. The prototype is the visual specification; the domain providers
/// are the only data source.
class CalendarPage extends ConsumerWidget {
  const CalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = R9CalendarStrings.of(context);
    final workspace = ref.watch(r9WorkspaceProvider);
    final now = ref.watch(r9ClockProvider);
    final today = r9Day(now);
    final browse = workspace.browseDate;
    final mode = ref.watch(calendarViewModeProvider);
    final calendars = ref.watch(r9CalendarsProvider);
    final hidden = ref.watch(r9HiddenCalendarsProvider);
    final systemCalendars =
        ref.watch(systemCalendarCalendarsProvider).valueOrNull ??
        const <ExternalCalendarInfo>[];
    final systemDisabled =
        ref.watch(systemCalendarEnabledProvider) ?? const <String>{};
    final planningCount =
        ref.watch(unplannedTodosProvider).valueOrNull?.length ?? 0;

    final header = _CalendarHeader(
      mode: mode,
      browse: browse,
      today: today,
      strings: strings,
      hiddenCount:
          hidden.where(calendars.containsKey).length +
          systemCalendars.where((c) => systemDisabled.contains(c.id)).length,
      calendarCount: calendars.length + systemCalendars.length,
      onPrevious: () => _shift(ref, mode, browse, -1),
      onNext: () => _shift(ref, mode, browse, 1),
      onToday: () =>
          ref.read(r9WorkspaceProvider.notifier).setBrowseDate(today),
      onSearch: () {
        ref.read(r9SearchProvider.notifier).open(R9View.calendar);
        ref.read(r9WorkspaceProvider.notifier).openOverlay(R9Overlay.search);
      },
      onMode: (value) =>
          ref.read(calendarViewModeProvider.notifier).setViewMode(value),
      onPickDate: () => _pickDate(context, ref, browse, strings),
      onFilter: () => _showCalendarFilter(context, ref, calendars, strings),
      onAdd: () => openR9Composer(
        ref,
        R9ComposerSeed(
          kind: R9ComposerKind.event,
          origin: R9ComposerOrigin.calendar,
          date: browse,
          fresh: true,
        ),
      ),
      planOpen: workspace.planOpen,
      unscheduledCount:
          ref.watch(unplannedTodosProvider).valueOrNull?.length ?? 0,
      onTogglePlan: () => ref
          .read(r9WorkspaceProvider.notifier)
          .setPlanOpen(!workspace.planOpen),
    );
    final Widget content;
    if (context.r9Desktop) {
      content = _CalendarPeriodContent(
        anchor: browse,
        mode: mode,
        mobilePage: false,
      );
    } else {
      content = _CalendarMobilePager(
        key: ValueKey('calendar-pager-${mode.name}'),
        mode: mode,
      );
    }

    final body = Column(
      children: [
        header,
        const R9RecurrenceErrorBanner(),
        Expanded(
          child: context.r9Desktop || mode == CalendarViewMode.month
              ? content
              : Column(
                  children: [
                    Expanded(child: content),
                    // `mobile.js mobileWeek/mobileDay` end with `.m-weak`:
                    // “打开待安排 · N 项”. Month uses the agenda instead, and
                    // Day names the pick-one intent the prototype uses there.
                    _MobilePlanningBar(
                      strings: strings,
                      count: planningCount,
                      pickOne: mode == CalendarViewMode.day,
                      onTap: () => showR9PlanningSheet(
                        context,
                        ref,
                        today: today,
                        strings: strings,
                      ),
                    ),
                  ],
                ),
        ),
        R9ComposerSlot(origin: R9ComposerOrigin.calendar, fallbackDate: browse),
      ],
    );
    if (context.r9Desktop) return body;
    // The phone's composer slot already owns "new event"; the old floating
    // circle duplicated it and covered the last row.
    return body;
  }

  /// Week / Day on desktop: the time grid, with the 待安排 rail on the right
  /// when it is open.
  ///
  /// SPEC §10.3: 1180+ keeps Planning as a docked rail (252–280px below 1440,
  /// ~400px at 1440+ where it shares the right rail with the Inspector). At
  /// 1000–1179 the desktop is single-column, so Planning must not take a
  /// column away from the grid: it opens as an overlay drawer on top of the
  /// grid, closed by its own close button, a tap on the scrim, or Escape. A
  /// phone (<1000) gets the sheet from `showR9PlanningSheet` instead.
  static Widget _withPlanning(
    BuildContext context,
    WidgetRef ref,
    Widget grid,
    R9Workspace workspace,
    DateTime today,
    R9CalendarStrings strings,
    void Function(Todo todo, String? occurrence) openTodo,
  ) {
    final width = MediaQuery.sizeOf(context).width;
    final showPlan = workspace.planOpen && !workspace.hasDetail;
    if (width < R9Size.desktopBreakpoint) return grid;
    final panel = R9PlanningPanel(
      today: today,
      strings: strings,
      // ≥1440: the prototype gives Planning the full ~400px rail it shares
      // with the Inspector. 1180–1439 keeps the compact 252–280px rail.
      width: width >= 1440 ? 400 : 272,
      onClose: () => ref.read(r9WorkspaceProvider.notifier).setPlanOpen(false),
      onOpenTodo: (todo) => openTodo(todo, null),
    );
    if (width < R9Size.narrowDesktop) {
      return _NarrowPlanningDrawer(
        open: showPlan,
        onDismiss: () =>
            ref.read(r9WorkspaceProvider.notifier).setPlanOpen(false),
        panel: panel,
        child: grid,
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [Expanded(child: grid), if (showPlan) panel],
    );
  }

  static DateTime _safeMonth(DateTime date, int delta) {
    final first = DateTime(date.year, date.month + delta);
    final lastDay = DateTime(first.year, first.month + 1, 0).day;
    return DateTime(first.year, first.month, date.day.clamp(1, lastDay));
  }

  static void _shift(
    WidgetRef ref,
    CalendarViewMode mode,
    DateTime browse,
    int direction,
  ) {
    final next = switch (mode) {
      CalendarViewMode.month => _safeMonth(browse, direction),
      CalendarViewMode.week => r9AddDays(browse, 7 * direction),
      CalendarViewMode.day => r9AddDays(browse, direction),
    };
    ref.read(r9WorkspaceProvider.notifier).setBrowseDate(next);
  }

  static Future<void> _pickDate(
    BuildContext context,
    WidgetRef ref,
    DateTime browse,
    R9CalendarStrings strings,
  ) async {
    final picked = await showR9BrowsePicker(context, initial: browse);
    if (picked == null || !context.mounted) return;
    ref.read(r9WorkspaceProvider.notifier).setBrowseDate(picked);
  }

  static Future<void> _showExternalEventDetail(
    BuildContext context,
    WidgetRef ref,
    CalendaEventAdapter event,
    R9CalendarStrings strings,
  ) async {
    final service = ref.read(systemCalendarServiceProvider);
    String dateRange() {
      if (event.isAllDay) {
        final lastDay = event.end.subtract(const Duration(days: 1));
        final sameDay = r9SameDay(event.start, lastDay);
        final dates = sameDay
            ? strings.monthDay(event.start)
            : '${strings.monthDay(event.start)} – ${strings.monthDay(lastDay)}';
        return '$dates · ${strings.allDay}';
      }
      final sameDay = r9SameDay(event.start, event.end);
      final endPart = sameDay
          ? strings.clock(event.end)
          : '${strings.monthDay(event.end)} ${strings.clock(event.end)}';
      return '${strings.monthDay(event.start)} '
          '${strings.clock(event.start)}–$endPart';
    }

    Widget detailRow(String label, String value) {
      final ds = context.r9;
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: R9Type.micro.copyWith(color: ds.muted)),
            const SizedBox(height: 2),
            Text(
              value,
              style: R9Type.body.copyWith(fontSize: 13, color: ds.ink),
            ),
          ],
        ),
      );
    }

    await showR9Sheet<void>(
      context,
      desktopDialog: true,
      builder: (sheetContext) {
        final ds = sheetContext.r9;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      event.title,
                      style: R9Type.sheetTitle.copyWith(color: ds.ink),
                    ),
                  ),
                  const SizedBox(width: 8),
                  R9Badge(strings.readOnly, tone: R9BadgeTone.plan),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '${strings.systemEventReadOnly} · ${dateRange()}',
                style: R9Type.meta.copyWith(color: ds.muted),
              ),
              detailRow(
                strings.detailCalendar,
                event.externalCalendarName ?? strings.systemCalendarsGroup,
              ),
              if (event.location != null && event.location!.trim().isNotEmpty)
                detailRow(strings.detailLocation, event.location!),
              if (event.description != null &&
                  event.description!.trim().isNotEmpty)
                detailRow(strings.detailNotes, event.description!),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: R9Button(
                      label: strings.openInSystemCalendar,
                      variant: R9ButtonVariant.primary,
                      stretch: true,
                      onPressed: () async {
                        final opened = await service.openInSystemCalendar(
                          eventId: event.externalEventId ?? '',
                          start: event.start,
                        );
                        if (!sheetContext.mounted) return;
                        if (opened) {
                          Navigator.of(sheetContext).pop();
                        } else {
                          ScaffoldMessenger.maybeOf(
                            sheetContext,
                          )?.showR9SnackBar(
                            SnackBar(
                              content: Text(strings.openSystemCalendarFailed),
                            ),
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  R9Button(
                    label: strings.close,
                    variant: R9ButtonVariant.ghost,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  static Future<void> _showCalendarFilter(
    BuildContext context,
    WidgetRef ref,
    Map<int, Calendar> calendars,
    R9CalendarStrings strings,
  ) async {
    final draft = {...ref.read(hiddenCalendarIdsProvider)};
    final initialSystemDisabled = {
      ...?ref.read(systemCalendarEnabledProvider),
    };
    final draftSystemDisabled = {...initialSystemDisabled};
    String? filterError;
    await showR9Sheet<void>(
      context,
      desktopDialog: true,
      builder: (sheetContext) => Consumer(
        builder: (sheetContext, sheetRef, _) => StatefulBuilder(
          builder: (sheetContext, setState) {
            final ds = sheetContext.r9;
            final zh = Localizations.localeOf(sheetContext).languageCode == 'zh';
            final systemCalendars =
                sheetRef.watch(systemCalendarCalendarsProvider).valueOrNull ??
                const <ExternalCalendarInfo>[];
            final totalCount = calendars.length + systemCalendars.length;
            int visibleCount() =>
                calendars.values
                    .where((c) => !draft.contains(c.id))
                    .length +
                systemCalendars
                    .where((c) => !draftSystemDisabled.contains(c.id))
                    .length;
            final lastVisibleMessage = zh
                ? '至少需要保留一个可见日历'
                : 'At least one calendar must stay visible.';
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 10, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          strings.calendarsShown,
                          style: R9Type.sheetTitle.copyWith(color: ds.ink),
                        ),
                      ),
                      R9IconButton(
                        icon: Icons.close,
                        tooltip: r9s.close,
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          strings.daySparkCalendars,
                          style: R9Type.groupLabel.copyWith(color: ds.muted),
                        ),
                      ),
                      for (final calendar in calendars.values)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              R9Dot(
                                color: r9CalendarColor(
                                  calendars,
                                  calendar.id,
                                  sheetContext,
                                ),
                                size: 8,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  calendar.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: R9Type.body.copyWith(
                                    fontSize: 13,
                                    color: ds.ink,
                                  ),
                                ),
                              ),
                              if (calendar.isDefault)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 6,
                                    right: 8,
                                  ),
                                  child: R9Badge(
                                    strings.defaultCalendar,
                                    tone: R9BadgeTone.plan,
                                  ),
                                ),
                              R9Switch(
                                value: !draft.contains(calendar.id),
                                onChanged: (value) {
                                  if (!value && visibleCount() <= 1) {
                                    setState(
                                      () => filterError = lastVisibleMessage,
                                    );
                                    return;
                                  }
                                  setState(() {
                                    filterError = null;
                                    if (value) {
                                      draft.remove(calendar.id);
                                    } else {
                                      draft.add(calendar.id);
                                    }
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 6),
                        child: Text(
                          strings.systemCalendarsGroup,
                          style: R9Type.groupLabel.copyWith(color: ds.muted),
                        ),
                      ),
                      if (systemCalendars.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            strings.noSystemCalendars,
                            style: R9Type.meta.copyWith(color: ds.muted),
                          ),
                        )
                      else
                        for (final calendar in systemCalendars)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                R9Dot(
                                  color: Color(calendar.colorValue),
                                  size: 8,
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    calendar.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: R9Type.body.copyWith(
                                      fontSize: 13,
                                      color: ds.ink,
                                    ),
                                  ),
                                ),
                                R9Switch(
                                  value: !draftSystemDisabled.contains(
                                    calendar.id,
                                  ),
                                  onChanged: (value) {
                                    if (!value && visibleCount() <= 1) {
                                      setState(
                                        () => filterError = lastVisibleMessage,
                                      );
                                      return;
                                    }
                                    setState(() {
                                      filterError = null;
                                      if (value) {
                                        draftSystemDisabled.remove(calendar.id);
                                      } else {
                                        draftSystemDisabled.add(calendar.id);
                                      }
                                    });
                                  },
                                ),
                              ],
                            ),
                          ),
                      if (filterError != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            filterError!,
                            style: R9Type.meta.copyWith(color: ds.danger),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          strings.filterNote,
                          style: R9Type.micro.copyWith(
                            color: ds.muted,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
                  child: Row(
                    children: [
                      R9Button(
                        label: strings.showAll,
                        small: true,
                        variant: R9ButtonVariant.ghost,
                        onPressed: () {
                          setState(() {
                            filterError = null;
                            draft.clear();
                            draftSystemDisabled.clear();
                          });
                        },
                      ),
                      const Spacer(),
                      R9Button(
                        label: strings.done,
                        variant: R9ButtonVariant.primary,
                        onPressed: () {
                          if (totalCount > 0 && visibleCount() == 0) {
                            setState(() => filterError = lastVisibleMessage);
                            return;
                          }
                          ref.read(hiddenCalendarIdsProvider.notifier).replace({
                            ...draft,
                          });
                          final systemNotifier = sheetRef.read(
                            systemCalendarEnabledProvider.notifier,
                          );
                          for (final calendar in systemCalendars) {
                            final wasDisabled = initialSystemDisabled.contains(
                              calendar.id,
                            );
                            final isDisabled = draftSystemDisabled.contains(
                              calendar.id,
                            );
                            if (wasDisabled != isDisabled) {
                              systemNotifier.setEnabled(
                                calendar.id,
                                !isDisabled,
                              );
                            }
                          }
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static Future<void> _showSlotActions(
    BuildContext context,
    WidgetRef ref,
    DateTime day,
    DateTime start,
    DateTime end,
    R9CalendarStrings strings,
  ) async {
    // The prototype's slot menu has three actions: new event, new to-do with
    // this plan, and pick an existing unscheduled to-do. They are distinct
    // intents, not two.
    final choice = await showR9Sheet<_SlotAction>(
      context,
      desktopDialog: true,
      builder: (sheetContext) {
        final ds = sheetContext.r9;

        Widget action({
          required IconData icon,
          required String title,
          required String subtitle,
          required _SlotAction value,
        }) {
          return InkWell(
            onTap: () => Navigator.of(sheetContext).pop(value),
            borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(icon, size: 16, color: ds.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: R9Type.rowTitle.copyWith(
                            fontSize: 14,
                            color: ds.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: R9Type.micro.copyWith(
                            fontSize: 11,
                            color: ds.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 14, color: ds.faint),
                ],
              ),
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${strings.monthDay(day)} '
                '${strings.clock(start)}–${strings.clock(end)}',
                style: R9Type.sheetTitle.copyWith(color: ds.ink),
              ),
              const SizedBox(height: 8),
              action(
                icon: R9Icons.event,
                title: strings.newEvent,
                subtitle: strings.newEventHint,
                value: _SlotAction.event,
              ),
              Container(height: 1, color: ds.lineSoft),
              action(
                icon: R9Icons.todo,
                title: strings.newTodo,
                subtitle: strings.newTodoHint,
                value: _SlotAction.todo,
              ),
              Container(height: 1, color: ds.lineSoft),
              action(
                icon: Icons.playlist_add,
                title: strings.pickExistingTodo,
                subtitle: strings.pickExistingTodoHint,
                value: _SlotAction.pick,
              ),
              const SizedBox(height: 8),
              Text(
                strings.slotNote,
                style: R9Type.micro.copyWith(color: ds.muted, height: 1.6),
              ),
            ],
          ),
        );
      },
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case _SlotAction.event:
        openR9Composer(
          ref,
          R9ComposerSeed(
            kind: R9ComposerKind.event,
            origin: R9ComposerOrigin.calendar,
            date: day,
            start: start,
            end: end,
            fresh: true,
          ),
        );
      case _SlotAction.todo:
        openR9Composer(
          ref,
          R9ComposerSeed(
            kind: R9ComposerKind.todo,
            origin: R9ComposerOrigin.calendar,
            date: day,
            planStart: start,
            planEnd: end,
            fresh: true,
          ),
        );
      case _SlotAction.pick:
        await _pickExistingTodo(context, ref, start, end, strings);
    }
  }

  /// "Pick an existing to-do": write a plan for the tapped slot. A recurring
  /// to-do must bind a real occurrence before the plan exists (S49), and the
  /// list offers only genuinely unscheduled items.
  static Future<void> _pickExistingTodo(
    BuildContext context,
    WidgetRef ref,
    DateTime start,
    DateTime end,
    R9CalendarStrings strings,
  ) async {
    final todos =
        ref.read(unplannedTodosProvider).valueOrNull ?? const <Todo>[];
    final calendars = ref.read(r9CalendarsProvider);
    final hidden = ref.read(r9HiddenCalendarsProvider);
    final visible =
        todos.where((todo) => !hidden.contains(todo.calendarId)).toList()
          ..sort((a, b) => b.priority.compareTo(a.priority));
    if (visible.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showR9SnackBar(SnackBar(content: Text(strings.pickExistingEmpty)));
      return;
    }
    final picked = await showR9Sheet<Todo>(
      context,
      desktopDialog: true,
      builder: (sheetContext) {
        final ds = sheetContext.r9;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.pickExistingTitle,
                      style: R9Type.sheetTitle.copyWith(color: ds.ink),
                    ),
                  ),
                  R9IconButton(
                    icon: Icons.close,
                    iconSize: 15,
                    tooltip: r9s.close,
                    onPressed: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                children: [
                  for (final todo in visible)
                    InkWell(
                      onTap: () => Navigator.of(sheetContext).pop(todo),
                      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 46),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: ds.lineSoft),
                          ),
                        ),
                        child: Row(
                          children: [
                            R9Dot(
                              color: r9CalendarColor(
                                calendars,
                                todo.calendarId,
                                sheetContext,
                              ),
                              size: 6,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                todo.summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: R9Type.body.copyWith(
                                  fontSize: 13,
                                  color: ds.ink,
                                ),
                              ),
                            ),
                            if (todo.dueDate != null)
                              Text(
                                r9MdShort(todo.dueDate!),
                                style: R9Type.meta.copyWith(color: ds.muted),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
    if (picked == null || !context.mounted) return;
    String? occurrenceId;
    if (r9TodoRecurring(picked)) {
      final occurrence = await showR9OccurrencePicker(
        context,
        ref,
        todo: picked,
      );
      if (occurrence == null || !context.mounted) return;
      occurrenceId = occurrence.occurrenceId;
    }
    try {
      await ref.read(createTaskAllocationProvider)(
        todoId: picked.id,
        startAt: start,
        endAt: end,
        occurrenceId: occurrenceId,
      );
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showR9SnackBar(
        SnackBar(
          content: Text(
            strings.arranged(
              r9Md(start),
              strings.clock(start),
              strings.clock(end),
            ),
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 calendar: slot plan failed: $error');
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showR9SnackBar(SnackBar(content: Text(strings.moveFailed)));
      }
    }
  }

  static Future<void> _handleDrop({
    required BuildContext context,
    required WidgetRef ref,
    required Object data,
    required DateTime day,
    required int minute,
    required R9CalendarStrings strings,
  }) async {
    // Undo runs after the toast survives a page switch, so it reads from the
    // container captured here instead of a widget-scoped ref.
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final targetStart = DateTime(
      day.year,
      day.month,
      day.day,
      minute ~/ 60,
      minute % 60,
    );
    try {
      switch (data) {
        case _EventDragData(:final event, :final fromDay):
          if (event.isExternal) return;
          // Moving one occurrence of a series would shift the whole series,
          // which the writers cannot express; refuse instead of corrupting it.
          if (event.rrule != null && event.rrule!.isNotEmpty) {
            messenger?.showR9SnackBar(
              SnackBar(content: Text(strings.dragRecurringBlocked)),
            );
            return;
          }
          if (!r9SameDay(r9Day(fromDay), r9Day(event.start))) {
            messenger?.showR9SnackBar(
              SnackBar(content: Text(strings.dragEventTailBlocked)),
            );
            return;
          }
          final duration = event.end.difference(event.start);
          final safeDuration = duration.inMinutes > 0
              ? duration
              : const Duration(minutes: 15);
          final startDt = event.occurrenceStart != null
              ? event.seriesStart.add(targetStart.difference(event.start))
              : targetStart;
          final endDt = event.occurrenceStart != null
              ? event.seriesEnd.add(targetStart.difference(event.start))
              : targetStart.add(safeDuration);
          // U142: capture exactly what this move writes; Undo only restores it
          // while nothing newer has touched the event.
          final previousStart = event.occurrenceStart ?? event.start;
          final previousEnd = event.occurrenceStart != null
              ? event.seriesEnd
              : event.end;
          await container.read(updateEventProvider)(
            event.drifId,
            EventsCompanion(
              startDt: Value(startDt),
              endDt: Value(endDt),
              updatedAt: Value(DateTime.now()),
            ),
          );
          messenger
            ?..hideCurrentSnackBar()
            ..showR9SnackBar(
              SnackBar(
                content: Text(
                  strings.movedEventTo(
                    r9MdShort(targetStart),
                    strings.clock(targetStart),
                  ),
                ),
                action: SnackBarAction(
                  label: strings.undo,
                  onPressed: () => _undoEventMove(
                    container,
                    event.drifId,
                    movedToStart: startDt,
                    movedToEnd: endDt,
                    previousStart: previousStart,
                    previousEnd: previousEnd,
                    messenger: messenger,
                    errorMessage: strings.moveFailed,
                  ),
                ),
              ),
            );
        case _AllocationDragData(:final item, :final fromDay):
          final startAt = item.allocation.startAt.toLocal();
          if (!r9SameDay(r9Day(fromDay), r9Day(startAt))) {
            messenger?.showR9SnackBar(
              SnackBar(content: Text(strings.dragTailBlocked)),
            );
            return;
          }
          final duration = item.allocation.endAt.difference(
            item.allocation.startAt,
          );
          final safeDuration = duration.inMinutes > 0
              ? duration
              : const Duration(minutes: 15);
          final previousStart = item.allocation.startAt;
          final previousEnd = item.allocation.endAt;
          final nextEnd = targetStart.add(safeDuration);
          await container.read(rescheduleTaskAllocationProvider)(
            id: item.allocation.id,
            startAt: targetStart,
            endAt: nextEnd,
          );
          messenger
            ?..hideCurrentSnackBar()
            ..showR9SnackBar(
              SnackBar(
                content: Text(strings.movedUndo),
                action: SnackBarAction(
                  label: strings.undo,
                  onPressed: () => _undoAllocationMove(
                    container,
                    item.allocation.id,
                    movedToStart: targetStart,
                    movedToEnd: nextEnd,
                    previousStart: previousStart,
                    previousEnd: previousEnd,
                    messenger: messenger,
                    errorMessage: strings.moveFailed,
                  ),
                ),
              ),
            );
        case final Todo todo:
          await _dropTodo(
            context: context,
            ref: ref,
            todo: todo,
            start: targetStart,
            strings: strings,
            messenger: messenger,
          );
        default:
          return;
      }
    } catch (error) {
      debugPrint('r9 calendar: drop failed: $error');
      if (context.mounted) {
        final zh = Localizations.localeOf(context).languageCode == 'zh';
        final msg = _calendarDomainError(zh, error) ?? strings.moveFailed;
        messenger?.showR9SnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  static String? _calendarDomainError(bool zh, Object error) {
    if (error is ArgumentError) {
      final msg = '${error.message ?? error}';
      if (msg.contains('startDate cannot be after dueDate')) {
        return zh
            ? '开始日期不能晚于截止日期。'
            : 'Start cannot be after the due date.';
      }
    } else if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Only active TaskAllocations')) {
        return zh
            ? '该计划已不再处于有效状态。'
            : 'This planned block is no longer active.';
      }
      if (msg.contains('Unresolved TaskAllocation')) {
        return zh
            ? '该计划关联的重复实例无效，无法移动。'
            : 'This planned block refers to an unresolved occurrence.';
      }
      if (msg.contains('Recurring Todo requires an occurrenceId')) {
        return zh
            ? '重复待办必须先选择具体实例后再安排。'
            : 'Select a specific occurrence before scheduling a recurring to-do.';
      }
      if (msg.contains('Occurrence does not belong')) {
        return zh
            ? '所选实例不属于当前重复系列。'
            : 'That occurrence does not belong to the current series.';
      }
    }
    return null;
  }

  /// A planning row dropped onto a real slot creates a plan there. A recurring
  /// to-do needs the occurrence named first, exactly like the slot action.
  static Future<void> _dropTodo({
    required BuildContext context,
    required WidgetRef ref,
    required Todo todo,
    required DateTime start,
    required R9CalendarStrings strings,
    required ScaffoldMessengerState? messenger,
  }) async {
    final end = start.add(const Duration(hours: 1));
    String? occurrenceId;
    if (r9TodoRecurring(todo)) {
      final occurrence = await showR9OccurrencePicker(context, ref, todo: todo);
      if (occurrence == null || !context.mounted) return;
      occurrenceId = occurrence.occurrenceId;
    }
    try {
      await ref.read(createTaskAllocationProvider)(
        todoId: todo.id,
        startAt: start,
        endAt: end,
        occurrenceId: occurrenceId,
      );
      if (!context.mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showR9SnackBar(
          SnackBar(
            content: Text(
              strings.arranged(
                r9Md(start),
                strings.clock(start),
                strings.clock(end),
              ),
            ),
          ),
        );
    } catch (error) {
      debugPrint('r9 calendar: dropped plan failed: $error');
      if (context.mounted) {
        final zh = Localizations.localeOf(context).languageCode == 'zh';
        final msg = _calendarDomainError(zh, error) ?? strings.moveFailed;
        messenger?.showR9SnackBar(SnackBar(content: Text(msg)));
      }
    }
  }

  /// The bottom-edge drag shortens or extends a block. Events write their end;
  /// plans write a new interval through the allocation writer. Both offer Undo,
  /// and both refuse a tail segment or a series that cannot be expressed.
  static Future<void> _handleResize({
    required BuildContext context,
    required WidgetRef ref,
    required _GridSegment segment,
    required DateTime day,
    required int endMin,
    required R9CalendarStrings strings,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final dayStart = r9Day(day);
    final newEnd = dayStart.add(Duration(minutes: endMin));
    try {
      final event = segment.event;
      if (event != null) {
        if (!r9SameDay(event.start, dayStart)) {
          messenger?.showR9SnackBar(
            SnackBar(content: Text(strings.dragEventTailBlocked)),
          );
          return;
        }
        if (!newEnd.isAfter(event.start.add(const Duration(minutes: 15)))) {
          messenger?.showR9SnackBar(
            SnackBar(content: Text(strings.resizeTooShort)),
          );
          return;
        }
        final previousEnd = event.end;
        await container.read(updateEventProvider)(
          event.drifId,
          EventsCompanion(
            endDt: Value(newEnd),
            updatedAt: Value(DateTime.now()),
          ),
        );
        messenger
          ?..hideCurrentSnackBar()
          ..showR9SnackBar(
            SnackBar(
              content: Text(strings.resizedUndo),
              action: SnackBarAction(
                label: strings.undo,
                onPressed: () => _undoEventResize(
                  container,
                  event.drifId,
                  resizedTo: newEnd,
                  previousEnd: previousEnd,
                  messenger: messenger,
                  errorMessage: strings.moveFailed,
                ),
              ),
            ),
          );
        return;
      }
      final item = segment.allocation!;
      final startAt = item.allocation.startAt.toLocal();
      if (!r9SameDay(startAt, dayStart)) {
        messenger?.showR9SnackBar(
          SnackBar(content: Text(strings.dragTailBlocked)),
        );
        return;
      }
      if (!newEnd.isAfter(startAt.add(const Duration(minutes: 15)))) {
        messenger?.showR9SnackBar(
          SnackBar(content: Text(strings.resizeTooShort)),
        );
        return;
      }
      final previousEnd = item.allocation.endAt;
      await container.read(rescheduleTaskAllocationProvider)(
        id: item.allocation.id,
        startAt: item.allocation.startAt,
        endAt: newEnd,
      );
      messenger
        ?..hideCurrentSnackBar()
        ..showR9SnackBar(
          SnackBar(
            content: Text(strings.resizedUndo),
            action: SnackBarAction(
              label: strings.undo,
              onPressed: () => _undoAllocationResize(
                container,
                item.allocation.id,
                startAt: item.allocation.startAt,
                resizedTo: newEnd,
                previousEnd: previousEnd,
                messenger: messenger,
                errorMessage: strings.moveFailed,
              ),
            ),
          ),
        );
    } catch (error) {
      debugPrint('r9 calendar: resize failed: $error');
      if (context.mounted) {
        messenger?.showR9SnackBar(SnackBar(content: Text(strings.moveFailed)));
      }
    }
  }

  static Future<void> _undoEventResize(
    ProviderContainer container,
    int eventId, {
    required DateTime resizedTo,
    required DateTime previousEnd,
    ScaffoldMessengerState? messenger,
    String? errorMessage,
  }) async {
    try {
      final db = container.read(databaseProvider);
      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(eventId))).getSingleOrNull();
      if (row == null || !_sameInstant(row.endDt, resizedTo)) return;
      await container.read(updateEventProvider)(
        eventId,
        EventsCompanion(
          endDt: Value(previousEnd),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 calendar: undo event resize failed: $error');
      if (errorMessage != null) {
        messenger?.showR9SnackBar(SnackBar(content: Text(errorMessage)));
      }
    }
  }

  static Future<void> _undoAllocationResize(
    ProviderContainer container,
    int allocationId, {
    required DateTime startAt,
    required DateTime resizedTo,
    required DateTime previousEnd,
    ScaffoldMessengerState? messenger,
    String? errorMessage,
  }) async {
    try {
      final db = container.read(databaseProvider);
      final row = await (db.select(
        db.taskAllocations,
      )..where((a) => a.id.equals(allocationId))).getSingleOrNull();
      if (row == null || !_sameInstant(row.endAt, resizedTo)) return;
      await container.read(rescheduleTaskAllocationProvider)(
        id: allocationId,
        startAt: startAt,
        endAt: previousEnd,
      );
    } catch (error) {
      debugPrint('r9 calendar: undo allocation resize failed: $error');
      if (errorMessage != null) {
        messenger?.showR9SnackBar(SnackBar(content: Text(errorMessage)));
      }
    }
  }

  /// Undo a drag only if the record still holds the interval this move wrote;
  /// a later move or resize is newer work and blocks it.
  static Future<void> _undoEventMove(
    ProviderContainer container,
    int eventId, {
    required DateTime movedToStart,
    required DateTime movedToEnd,
    required DateTime previousStart,
    required DateTime previousEnd,
    ScaffoldMessengerState? messenger,
    String? errorMessage,
  }) async {
    try {
      final db = container.read(databaseProvider);
      final row = await (db.select(
        db.events,
      )..where((e) => e.id.equals(eventId))).getSingleOrNull();
      if (row == null) return;
      if (!_sameInstant(row.startDt, movedToStart) ||
          !_sameInstant(row.endDt, movedToEnd)) {
        return;
      }
      await container.read(updateEventProvider)(
        eventId,
        EventsCompanion(
          startDt: Value(previousStart),
          endDt: Value(previousEnd),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 calendar: undo event move failed: $error');
      if (errorMessage != null) {
        messenger?.showR9SnackBar(SnackBar(content: Text(errorMessage)));
      }
    }
  }

  static Future<void> _undoAllocationMove(
    ProviderContainer container,
    int allocationId, {
    required DateTime movedToStart,
    required DateTime movedToEnd,
    required DateTime previousStart,
    required DateTime previousEnd,
    ScaffoldMessengerState? messenger,
    String? errorMessage,
  }) async {
    try {
      final db = container.read(databaseProvider);
      final row = await (db.select(
        db.taskAllocations,
      )..where((a) => a.id.equals(allocationId))).getSingleOrNull();
      if (row == null) return;
      if (!_sameInstant(row.startAt, movedToStart) ||
          !_sameInstant(row.endAt, movedToEnd)) {
        return;
      }
      await container.read(rescheduleTaskAllocationProvider)(
        id: allocationId,
        startAt: previousStart,
        endAt: previousEnd,
      );
    } catch (error) {
      debugPrint('r9 calendar: undo allocation move failed: $error');
      if (errorMessage != null) {
        messenger?.showR9SnackBar(SnackBar(content: Text(errorMessage)));
      }
    }
  }

  static bool _sameInstant(DateTime a, DateTime b) =>
      a.toUtc().millisecondsSinceEpoch == b.toUtc().millisecondsSinceEpoch;
}

/// Phone Month / Week / Day paging as true page views: adjacent pages are
/// built and follow the finger, so swiping never flashes a page spinner.
/// The header title updates when `onPageChanged` settles on a new period.
class _CalendarMobilePager extends ConsumerStatefulWidget {
  const _CalendarMobilePager({super.key, required this.mode});

  final CalendarViewMode mode;

  @override
  ConsumerState<_CalendarMobilePager> createState() =>
      _CalendarMobilePagerState();
}

class _CalendarMobilePagerState extends ConsumerState<_CalendarMobilePager> {
  static const int _centerPage = 10000;
  static const int _pageCount = 20001;

  late DateTime _anchor;
  late int _anchorPage;
  late final PageController _controller;

  @override
  void initState() {
    super.initState();
    _anchor = r9Day(ref.read(r9WorkspaceProvider).browseDate);
    _anchorPage = _centerPage;
    _controller = PageController(initialPage: _centerPage);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  DateTime _addPeriod(DateTime date, int delta) => switch (widget.mode) {
    CalendarViewMode.month => CalendarPage._safeMonth(date, delta),
    CalendarViewMode.week => r9AddDays(date, 7 * delta),
    CalendarViewMode.day => r9AddDays(date, delta),
  };

  void _handlePageChanged(int index) {
    if (index == _anchorPage) return;
    final next = _addPeriod(_anchor, index - _anchorPage);
    setState(() {
      _anchor = next;
      _anchorPage = index;
    });
    ref.read(r9WorkspaceProvider.notifier).setBrowseDate(next);
  }

  void _handleExternalBrowse(DateTime date) {
    final target = r9Day(date);
    if (r9SameDay(target, _anchor)) return;
    final forward = _addPeriod(_anchor, 1);
    final backward = _addPeriod(_anchor, -1);
    int? delta;
    if (r9SameDay(target, forward)) {
      delta = 1;
    } else if (r9SameDay(target, backward)) {
      delta = -1;
    }
    if (delta != null && _controller.hasClients) {
      final targetPage = _anchorPage + delta;
      if (R9Motion.reduce(context)) {
        _controller.jumpToPage(targetPage);
      } else {
        _controller.animateToPage(
          targetPage,
          duration: R9Motion.page,
          curve: R9Motion.enter,
        );
      }
      return;
    }
    // A long jump (date picker, Today) swaps in place with no animation, just
    // like PageView.jumpToPage.
    setState(() => _anchor = target);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<DateTime>(
      r9WorkspaceProvider.select((state) => state.browseDate),
      (_, next) => _handleExternalBrowse(next),
    );
    return PageView.builder(
      controller: _controller,
      allowImplicitScrolling: true,
      onPageChanged: _handlePageChanged,
      itemCount: _pageCount,
      itemBuilder: (context, index) {
        final pageAnchor = _addPeriod(_anchor, index - _anchorPage);
        return KeyedSubtree(
          key: ValueKey(index),
          child: _CalendarPeriodContent(
            anchor: pageAnchor,
            mode: widget.mode,
            mobilePage: true,
          ),
        );
      },
    );
  }
}

/// Loads and renders one calendar period (the visible page, or one of the
/// pre-built neighbours on phone). Keeping data loading per page means a
/// swipe only waits on the page that enters, never replacing the whole
/// calendar with a spinner.
class _CalendarPeriodContent extends ConsumerWidget {
  const _CalendarPeriodContent({
    required this.anchor,
    required this.mode,
    required this.mobilePage,
  });

  final DateTime anchor;
  final CalendarViewMode mode;
  final bool mobilePage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = R9CalendarStrings.of(context);
    final workspace = ref.watch(r9WorkspaceProvider);
    final now = ref.watch(r9ClockProvider);
    final today = r9Day(now);
    final browse = r9Day(anchor);
    final calendars = ref.watch(r9CalendarsProvider);
    final hidden = ref.watch(r9HiddenCalendarsProvider);
    final systemCalendars =
        ref.watch(systemCalendarCalendarsProvider).valueOrNull ??
        const <ExternalCalendarInfo>[];
    final systemDisabled =
        ref.watch(systemCalendarEnabledProvider) ?? const <String>{};
    final hasHiddenCalendars =
        hidden.any(calendars.containsKey) ||
        systemCalendars.any((c) => systemDisabled.contains(c.id));

    final days = switch (mode) {
      CalendarViewMode.month => r9MonthGrid(browse),
      CalendarViewMode.week => r9WeekDays(browse),
      CalendarViewMode.day => <DateTime>[browse],
    };
    final rangeStart = days.first;
    final rangeEnd = r9AddDays(days.last, 1);
    final rangeKey = r9RangeKey(rangeStart, rangeEnd);

    final eventAsync = ref.watch(eventCandidatesInDateRangeProvider(rangeKey));
    final allocationAsync = ref.watch(
      taskAllocationsInDateRangeProvider(rangeKey),
    );
    final todoAsync = ref.watch(pendingTodosProvider);
    final instanceStateAsync = ref.watch(actionTaskInstanceStatesProvider);
    // A failed query is not an empty calendar. Keep the real error visible
    // with a retry instead of drawing a clean page that is quietly wrong.
    final loadError =
        eventAsync.error ??
        allocationAsync.error ??
        todoAsync.error ??
        instanceStateAsync.error;
    if (loadError != null) {
      return _CalendarLoadError(
        message: strings.loadFailed,
        retryLabel: strings.retry,
        onRetry: () {
          ref.invalidate(eventCandidatesInDateRangeProvider(rangeKey));
          ref.invalidate(taskAllocationsInDateRangeProvider(rangeKey));
          ref.invalidate(pendingTodosProvider);
          ref.invalidate(actionTaskInstanceStatesProvider);
        },
      );
    }
    if ([
      eventAsync,
      allocationAsync,
      todoAsync,
      instanceStateAsync,
    ].any((value) => value.isLoading && !value.hasValue)) {
      return const Center(child: CircularProgressIndicator());
    }
    final eventRows = eventAsync.valueOrNull ?? const <Event>[];
    final allocationRows =
        allocationAsync.valueOrNull ?? const <TaskAllocationCalendarItem>[];
    final todos = todoAsync.valueOrNull ?? const <Todo>[];
    final instanceStates =
        instanceStateAsync.valueOrNull ?? const <TaskInstanceState>[];
    final events = r9ExpandEvents(
      eventRows,
      rangeStart,
      rangeEnd,
      calendars,
      context,
    );
    final systemOverlay = ref
        .watch(
          systemCalendarOverlayProvider((start: rangeStart, end: rangeEnd)),
        )
        .valueOrNull;
    final externalEvents = <CalendaEventAdapter>[];
    if (systemOverlay != null) {
      final byId = {
        for (final calendar in systemOverlay.calendars) calendar.id: calendar,
      };
      for (var index = 0; index < systemOverlay.events.length; index++) {
        final row = systemOverlay.events[index];
        final calendar = byId[row.calendarId];
        externalEvents.add(
          CalendaEventAdapter(
            drifId: -1,
            calendarId: -(index + 1),
            title: row.title.trim().isEmpty ? strings.untitledEvent : row.title,
            start: row.start,
            end: row.end,
            description: row.notes,
            location: row.location,
            color: Color(calendar?.colorValue ?? 0xFF5F7183),
            isAllDay: row.allDay,
            isExternal: true,
            externalEventId: row.eventId,
            externalCalendarId: row.calendarId,
            externalCalendarName:
                calendar?.name ?? strings.systemCalendarsGroup,
          ),
        );
      }
    }

    final model = _CalendarModel.build(
      days: days,
      events: [...events, ...externalEvents],
      allocations: allocationRows,
      todos: todos,
      instanceStates: instanceStates,
      hidden: hidden,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
    );

    void openEvent(CalendaEventAdapter event) {
      if (event.isExternal) {
        CalendarPage._showExternalEventDetail(context, ref, event, strings);
        return;
      }
      ref
          .read(r9WorkspaceProvider.notifier)
          .openEvent(event.drifId, occurrenceStart: event.occurrenceStart);
    }

    void openTodo(Todo todo, String? occurrence) => ref
        .read(r9WorkspaceProvider.notifier)
        .openTodo(todo.id, occurrence: occurrence);
    void selectDay(DateTime day) =>
        ref.read(r9WorkspaceProvider.notifier).setBrowseDate(day);
    void enterDay(DateTime day) {
      ref.read(r9WorkspaceProvider.notifier).setBrowseDate(day);
      ref
          .read(calendarViewModeProvider.notifier)
          .setViewMode(CalendarViewMode.day);
    }

    void openSlot(DateTime day, DateTime start, DateTime end) =>
        CalendarPage._showSlotActions(context, ref, day, start, end, strings);
    Future<void> drop(Object data, DateTime day, int minute) =>
        CalendarPage._handleDrop(
          context: context,
          ref: ref,
          data: data,
          day: day,
          minute: minute,
          strings: strings,
        );
    Future<void> resize(_GridSegment segment, DateTime day, int endMin) =>
        CalendarPage._handleResize(
          context: context,
          ref: ref,
          segment: segment,
          day: day,
          endMin: endMin,
          strings: strings,
        );

    switch (mode) {
      case CalendarViewMode.month:
        final board = _MonthBoard(
          days: days,
          browse: browse,
          today: today,
          now: now,
          model: model,
          calendars: calendars,
          strings: strings,
          fill: context.r9Desktop,
          onSelect: selectDay,
          onEnterDay: enterDay,
          onOpenEvent: openEvent,
          onOpenTodo: openTodo,
        );
        final agenda = _AgendaPanel(
          day: browse,
          today: today,
          now: now,
          digest: model.day(browse),
          calendars: calendars,
          strings: strings,
          hasHiddenCalendars: hasHiddenCalendars,
          onDayView: () => enterDay(browse),
          onOpenEvent: openEvent,
          onOpenTodo: openTodo,
        );
        if (!mobilePage) {
          if (workspace.hasDetail) return board;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: board),
              Container(
                width: 302,
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: context.r9.line)),
                ),
                child: agenda,
              ),
            ],
          );
        }
        return ListView(
          key: PageStorageKey('calendar-month-${browse.year}-${browse.month}'),
          padding: EdgeInsets.zero,
          children: [
            board,
            const SizedBox(height: 10),
            // mobile.js `mobileMonth`: the day agenda flows in the same page
            // scroll under the grid, not in a fixed 340px pane.
            _AgendaPanel(
              day: browse,
              today: today,
              now: now,
              digest: model.day(browse),
              calendars: calendars,
              strings: strings,
              hasHiddenCalendars: hasHiddenCalendars,
              onDayView: () => enterDay(browse),
              onOpenEvent: openEvent,
              onOpenTodo: openTodo,
              scrollable: false,
            ),
            _MobilePlanningBar(
              strings: strings,
              count: ref.watch(unplannedTodosProvider).valueOrNull?.length ?? 0,
              onTap: () => showR9PlanningSheet(
                context,
                ref,
                today: today,
                strings: strings,
              ),
            ),
          ],
        );
      case CalendarViewMode.week:
        final grid = _TimeGrid(
          key: ValueKey('week-${days.first.millisecondsSinceEpoch}'),
          storageKey: PageStorageKey(
            'calendar-grid-week-${days.first.millisecondsSinceEpoch}',
          ),
          days: days,
          browse: browse,
          today: today,
          now: now,
          model: model,
          calendars: calendars,
          strings: strings,
          onSelectDay: selectDay,
          onOpenEvent: openEvent,
          onOpenTodo: openTodo,
          onSlot: openSlot,
          onDrop: drop,
          onResize: resize,
        );
        if (!mobilePage) {
          return CalendarPage._withPlanning(
            context,
            ref,
            grid,
            workspace,
            today,
            strings,
            openTodo,
          );
        }
        return Column(
          children: [
            _WeekStrip(
              days: days,
              browse: browse,
              today: today,
              model: model,
              strings: strings,
              onSelect: selectDay,
              onEnterDay: enterDay,
            ),
            // R13-7 / P2-3: Week is a 7-day overview rather than a single-day
            // agenda. Each day shows its own date, weekday and entries; tapping
            // a day selects it and switches to the day view.
            Expanded(
              child: _MobileWeekOverview(
                days: days,
                today: today,
                browse: browse,
                model: model,
                strings: strings,
                onEnterDay: enterDay,
              ),
            ),
          ],
        );
      case CalendarViewMode.day:
        final grid = _TimeGrid(
          key: ValueKey('day-${browse.millisecondsSinceEpoch}'),
          storageKey: PageStorageKey(
            'calendar-grid-day-${browse.millisecondsSinceEpoch}',
          ),
          days: [browse],
          browse: browse,
          today: today,
          now: now,
          model: model,
          calendars: calendars,
          strings: strings,
          onSelectDay: selectDay,
          onOpenEvent: openEvent,
          onOpenTodo: openTodo,
          onSlot: openSlot,
          onDrop: drop,
          onResize: resize,
        );
        if (!mobilePage) {
          return CalendarPage._withPlanning(
            context,
            ref,
            grid,
            workspace,
            today,
            strings,
            openTodo,
          );
        }
        return _MobileDayView(
          day: browse,
          today: today,
          now: now,
          digest: model.day(browse),
          calendars: calendars,
          strings: strings,
          hasHiddenCalendars: hasHiddenCalendars,
          onOpenEvent: openEvent,
          onOpenTodo: openTodo,
          onSlot: (DateTime start, DateTime end) =>
              openSlot(browse, start, end),
        );
    }
  }
}

class _CalendarHeader extends StatelessWidget {
  const _CalendarHeader({
    required this.mode,
    required this.browse,
    required this.today,
    required this.strings,
    required this.hiddenCount,
    required this.calendarCount,
    required this.onPrevious,
    required this.onNext,
    required this.onToday,
    required this.onSearch,
    required this.onMode,
    required this.onPickDate,
    required this.onFilter,
    required this.onAdd,
    required this.planOpen,
    required this.onTogglePlan,
    this.unscheduledCount = 0,
  });

  final CalendarViewMode mode;
  final DateTime browse;
  final DateTime today;
  final R9CalendarStrings strings;
  final int hiddenCount;
  final int calendarCount;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onToday;
  final VoidCallback onSearch;
  final ValueChanged<CalendarViewMode> onMode;
  final VoidCallback onPickDate;
  final VoidCallback onFilter;
  final VoidCallback onAdd;

  /// The 待安排 rail is only offered in Week / Day (the prototype hides it in
  /// Month, where the right rail is the day agenda instead).
  final bool planOpen;
  final VoidCallback onTogglePlan;
  final int unscheduledCount;

  String get _title => switch (mode) {
    CalendarViewMode.month => strings.monthYear(browse),
    CalendarViewMode.week => strings.weekRange(
      r9WeekDays(browse).first,
      r9WeekDays(browse).last,
    ),
    CalendarViewMode.day => strings.dayTitle(browse),
  };

  /// Narrow desktop header: the weekday and unit spaces drop so the date
  /// still fits beside the view switch and filter.
  String get _titleCompact => switch (mode) {
    CalendarViewMode.month => strings.monthYearCompact(browse),
    CalendarViewMode.week => _title,
    CalendarViewMode.day => strings.dayTitleCompact(browse),
  };

  /// mobile.js: `S.mobCalView === 'month' ? DS.monthLabel(browse)
  /// : U.md(browse) + ' 周' + U.wd(browse)`. Week and Day both name the
  /// selected day, not a range — the strip under the title already shows
  /// which seven days are on screen.
  String get _mobileTitleFull => mode == CalendarViewMode.month
      ? strings.monthYear(browse)
      : strings.dayTitle(browse);

  /// Compact phone header forms used when the full title would ellipsise.
  String get _mobileTitleCompact => mode == CalendarViewMode.month
      ? strings.monthYearCompact(browse)
      : strings.dayTitleCompact(browse);

  static const double _titleChrome = 5 + 11; // gap + expand chevron

  bool _titleFits(
    BuildContext context,
    String label,
    TextStyle style,
    double availableWidth,
    double horizontalPadding,
  ) {
    final effective = DefaultTextStyle.of(context).style.merge(style);
    final painter = TextPainter(
      text: TextSpan(text: label, style: effective),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxLines: 1,
    )..layout();
    return painter.width + horizontalPadding + _titleChrome <=
        availableWidth + 0.5;
  }

  Widget _titleButton(
    BuildContext context,
    String label,
    TextStyle style, {
    double horizontalPadding = 4,
    double chevronSize = 13,
    bool scaleDown = false,
  }) {
    final ds = context.r9;
    final text = Text(
      label,
      maxLines: 1,
      overflow: scaleDown ? TextOverflow.visible : TextOverflow.ellipsis,
      softWrap: false,
      style: style,
    );
    return InkWell(
      onTap: onPickDate,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 6,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: scaleDown
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: text,
                    )
                  : text,
            ),
            const SizedBox(width: 5),
            Icon(Icons.expand_more, size: chevronSize, color: ds.faint),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final titleStyle = R9Type.rowTitle.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: ds.ink,
    );
    final previous = R9IconButton(
      icon: Icons.chevron_left,
      tooltip: strings.previous,
      onPressed: onPrevious,
    );
    final next = R9IconButton(
      icon: Icons.chevron_right,
      tooltip: strings.next,
      onPressed: onNext,
    );
    // “今天” is a text action on both widths: the old calendar-shaped icon
    // read as “open calendar” instead of “back to today”. It dims when the
    // browsed date already is today so a tap never looks broken.
    final atToday = r9SameDay(browse, today);
    final todayButton = R9Button(
      label: strings.today,
      small: true,
      variant: R9ButtonVariant.ghost,
      onPressed: atToday ? null : onToday,
    );
    final segmented = R9Segmented<CalendarViewMode>(
      value: mode,
      onChanged: onMode,
      options: [
        R9SegmentedOption(CalendarViewMode.month, strings.month),
        R9SegmentedOption(CalendarViewMode.week, strings.week),
        R9SegmentedOption(CalendarViewMode.day, strings.day),
      ],
    );
    final visibleCount = calendarCount == 0 ? 0 : calendarCount - hiddenCount;
    final filterTooltip = calendarCount == 0
        ? strings.showCalendars
        : strings.calendarCount(visibleCount, calendarCount);
    // calendar.js `.cal-head` prints the visibility as a labelled button
    // (日历 n/N) beside the view switch; the phone header keeps the icon only.
    final filter = context.r9Desktop
        ? R9Button(
            label: calendarCount == 0
                ? strings.showCalendars
                : strings.calendarCount(visibleCount, calendarCount),
            small: true,
            icon: Icons.filter_alt_outlined,
            onPressed: onFilter,
          )
        : R9IconButton(
            icon: Icons.filter_alt_outlined,
            tooltip: filterTooltip,
            onPressed: onFilter,
          );
    // Week / Day can plan onto the grid, so they offer the 待安排 rail toggle.
    final planToggle = mode == CalendarViewMode.month
        ? null
        : R9Button(
            label: '${strings.planning} $unscheduledCount',
            small: true,
            variant: planOpen
                ? R9ButtonVariant.primary
                : R9ButtonVariant.standard,
            icon: R9Icons.plan,
            onPressed: onTogglePlan,
          );
    final add = R9IconButton(
      icon: Icons.add,
      tooltip: strings.newEvent,
      onPressed: onAdd,
      iconSize: 18,
    );

    if (!context.r9Desktop) {
      // mobile.js `.m-cal-title h1`: the phone title is 19px, tabular, with
      // the chevron; the header carries a clock (回到今天) and a filter, while
      // creating an event lives in the floating + (`.m-fab`).
      final mobileStyle = R9Type.rowTitle.copyWith(
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: ds.ink,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
      // mobile.js `.m-top` (56px) + `.m-calbar` (2px 10px 8px): the title,
      // clock and filter share one band; ‹ tabs › sit on the row beneath.
      return Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.line)),
        ),
        child: Column(
          children: [
            SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Row(
                  children: [
                    // `Expanded` + start alignment: the title owns the free
                    // width so a long day label never ellipsises against a
                    // competing Spacer, but the tap target stays the label.
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            // Prefer the full spaced date while it fits; fall
                            // back to the compact form so a narrow phone keeps
                            // the whole date instead of “2026 年 …”.
                            final full = _mobileTitleFull;
                            final label =
                                _titleFits(
                                  context,
                                  full,
                                  mobileStyle,
                                  constraints.maxWidth,
                                  12,
                                )
                                ? full
                                : _mobileTitleCompact;
                            return _titleButton(
                              context,
                              label,
                              mobileStyle,
                              horizontalPadding: 6,
                              chevronSize: 11,
                              scaleDown: true,
                            );
                          },
                        ),
                      ),
                    ),
                    R9Button(
                      label: strings.today,
                      height: 44,
                      variant: R9ButtonVariant.ghost,
                      onPressed: atToday ? null : onToday,
                    ),
                    R9IconButton(
                      icon: Icons.filter_alt_outlined,
                      size: R9Size.touchTarget,
                      iconSize: 17,
                      tooltip: filterTooltip,
                      onPressed: onFilter,
                    ),
                    const R9AiEntryButton(),
                    R9IconButton(
                      icon: Icons.search,
                      size: R9Size.touchTarget,
                      iconSize: 18,
                      tooltip: r9s.search,
                      onPressed: onSearch,
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
              child: Row(
                children: [
                  previous,
                  const SizedBox(width: 8),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 288),
                        child: R9Segmented<CalendarViewMode>(
                          value: mode,
                          onChanged: onMode,
                          expanded: true,
                          options: [
                            R9SegmentedOption(
                              CalendarViewMode.month,
                              strings.month,
                            ),
                            R9SegmentedOption(
                              CalendarViewMode.week,
                              strings.week,
                            ),
                            R9SegmentedOption(
                              CalendarViewMode.day,
                              strings.day,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  next,
                ],
              ),
            ),
          ],
        ),
      );
    }

    // The desktop toolbar must survive the English labels beside the 400px
    // detail pane and across the whole narrow-desktop band (1000–1179).
    // Below the 1180 wide breakpoint it tightens: compact date, icon-only
    // Today / calendar filter, smaller gutter — so the view switch and +
    // never overflow.
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < R9Size.narrowDesktop;
        final titleLabel = compact ? _titleCompact : _title;
        final titleWidth = compact ? 148.0 : 220.0;
        final todayAction = compact
            ? R9IconButton(
                icon: Icons.today_outlined,
                tooltip: strings.today,
                size: 36,
                iconSize: 16,
                onPressed: atToday ? null : onToday,
              )
            : todayButton;
        final filterAction = compact
            ? R9IconButton(
                icon: Icons.filter_alt_outlined,
                tooltip: filterTooltip,
                size: 36,
                iconSize: 16,
                onPressed: onFilter,
              )
            : filter;
        return Container(
          height: 58,
          padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 26),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: ds.line)),
          ),
          child: Row(
            children: [
              // calendar.js `cal-nav` order: ‹ · title · › · 今天.
              previous,
              const SizedBox(width: 2),
              SizedBox(
                width: titleWidth,
                child: _titleButton(context, titleLabel, titleStyle),
              ),
              const SizedBox(width: 2),
              next,
              const SizedBox(width: 4),
              todayAction,
              const Spacer(),
              segmented,
              SizedBox(width: compact ? 4 : 8),
              filterAction,
              SizedBox(width: compact ? 4 : 8),
              Visibility(
                visible: planToggle != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child:
                    planToggle ??
                    R9Button(
                      label: '${strings.planning} $unscheduledCount',
                      small: true,
                      icon: R9Icons.plan,
                      onPressed: onTogglePlan,
                    ),
              ),
              add,
            ],
          ),
        );
      },
    );
  }
}

class _CalendarLoadError extends StatelessWidget {
  const _CalendarLoadError({
    required this.message,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cloud_off_outlined, size: 28, color: ds.muted),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: R9Type.body.copyWith(color: ds.muted),
            ),
            const SizedBox(height: 16),
            TextButton(onPressed: onRetry, child: Text(retryLabel)),
          ],
        ),
      ),
    );
  }
}

class _CalendarModel {
  const _CalendarModel._(this.byDay);

  final Map<DateTime, _DayDigest> byDay;

  _DayDigest day(DateTime day) =>
      byDay[r9Day(day)] ?? _DayDigest.empty(r9Day(day));

  factory _CalendarModel.build({
    required List<DateTime> days,
    required List<CalendaEventAdapter> events,
    required List<TaskAllocationCalendarItem> allocations,
    required List<Todo> todos,
    required List<TaskInstanceState> instanceStates,
    required Set<int> hidden,
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) {
    final dueByDay = _dueByDay(
      todos: todos,
      instanceStates: instanceStates,
      hidden: hidden,
      rangeStart: rangeStart,
      rangeEnd: rangeEnd,
    );
    final byDay = <DateTime, _DayDigest>{};
    for (final day in days) {
      final start = r9Day(day);
      final end = r9AddDays(start, 1);
      final dayEvents =
          <CalendaEventAdapter>[
            for (final event in events)
              if (!hidden.contains(event.calendarId) &&
                  event.start.isBefore(end) &&
                  event.end.isAfter(start))
                event,
          ]..sort((a, b) {
            if (a.isAllDay != b.isAllDay) return a.isAllDay ? -1 : 1;
            return a.start.compareTo(b.start);
          });
      final dayAllocations = <TaskAllocationCalendarItem>[
        for (final item in allocations)
          if (!hidden.contains(item.todo.calendarId) &&
              item.allocation.startAt.toLocal().isBefore(end) &&
              item.allocation.endAt.toLocal().isAfter(start))
            item,
      ]..sort((a, b) => a.allocation.startAt.compareTo(b.allocation.startAt));
      final dues = [...?dueByDay[start]]..sort((a, b) => a.at.compareTo(b.at));
      byDay[start] = _DayDigest(
        day: start,
        events: dayEvents,
        allocations: dayAllocations,
        dues: dues,
      );
    }
    return _CalendarModel._(byDay);
  }

  static Map<DateTime, List<_DueItem>> _dueByDay({
    required List<Todo> todos,
    required List<TaskInstanceState> instanceStates,
    required Set<int> hidden,
    required DateTime rangeStart,
    required DateTime rangeEnd,
  }) {
    final out = <DateTime, List<_DueItem>>{};
    void add(DateTime day, _DueItem item) {
      final key = r9Day(day);
      if (key.isBefore(rangeStart) || !key.isBefore(rangeEnd)) return;
      out.putIfAbsent(key, () => []).add(item);
    }

    TaskInstanceState? stateFor(Todo todo, String occurrenceId) {
      for (final state in instanceStates) {
        if (state.occurrenceId != occurrenceId) continue;
        if (todo.syncId != null && state.todoSyncId != todo.syncId) continue;
        return state;
      }
      return null;
    }

    for (final todo in todos) {
      final due = todo.dueDate;
      if (due == null) continue;
      if (hidden.contains(todo.calendarId)) continue;
      if (todo.deletedAt != null || todo.parentId != null) continue;
      if (r9TodoDone(todo) || r9TodoCancelled(todo)) continue;
      final hasTime = r9TodoHasTime(todo);
      if (!r9TodoRecurring(todo)) {
        add(
          due,
          _DueItem(todo: todo, occurrenceId: null, at: due, hasTime: hasTime),
        );
        continue;
      }
      try {
        final expansion = expandTodoOccurrences(
          todo,
          startInclusive: rangeStart,
          endExclusive: rangeEnd,
          maxOccurrences: 64,
        );
        if (expansion.status == TodoOccurrenceExpansionStatus.expanded) {
          for (final occurrence in expansion.occurrences) {
            // A completed or skipped instance is not a pending deadline; the
            // calendar must read the same sparse state Today does.
            final state = stateFor(todo, occurrence.occurrenceId);
            if (r9InstanceSettled(state)) continue;
            // The instance owns both its day and its nominal type. Rebuilding
            // either from the series (`todo.dueDate`, `dueHasTime`) loses a
            // DATE series and shifts a DATE-TIME series across zones.
            final at = r9OccurrenceDue(occurrence);
            if (at == null) continue;
            add(
              at,
              _DueItem(
                todo: todo,
                occurrenceId: occurrence.occurrenceId,
                at: at,
                hasTime: r9OccurrenceHasTime(occurrence),
              ),
            );
          }
        }
      } catch (error) {
        // A malformed rule must not take the calendar down. It also must not
        // be shown as a gap-free ordinary deadline that has no instance.
        debugPrint('r9 calendar: recurring todo expand failed for ${todo.id}: $error');
      }
    }
    return out;
  }
}

class _DayDigest {
  const _DayDigest({
    required this.day,
    required this.events,
    required this.allocations,
    required this.dues,
  });

  const _DayDigest.empty(DateTime day)
    : this(day: day, events: const [], allocations: const [], dues: const []);

  final DateTime day;
  final List<CalendaEventAdapter> events;
  final List<TaskAllocationCalendarItem> allocations;
  final List<_DueItem> dues;

  bool get isEmpty => events.isEmpty && allocations.isEmpty && dues.isEmpty;

  int get count => events.length + allocations.length + dues.length;

  List<CalendaEventAdapter> get allDayEvents =>
      events.where((event) => event.isAllDay).toList();

  List<CalendaEventAdapter> get timedEvents =>
      events.where((event) => !event.isAllDay).toList();

  List<_DueItem> get timedDues =>
      dues.where((due) => due.hasTime).toList()
        ..sort((a, b) => a.startMin.compareTo(b.startMin));
}

class _DueItem {
  const _DueItem({
    required this.todo,
    required this.occurrenceId,
    required this.at,
    required this.hasTime,
  });

  final Todo todo;
  final String? occurrenceId;
  final DateTime at;
  final bool hasTime;

  int get startMin => r9Minutes(at);

  bool isOverdue(DateTime today, DateTime now) {
    final day = r9Day(at);
    if (day.isBefore(today)) return true;
    if (day.isAfter(today)) return false;
    return hasTime && at.isBefore(now);
  }
}

enum _SlotAction { event, todo, pick }

sealed class _CalendarDragData {
  const _CalendarDragData();
}

class _EventDragData extends _CalendarDragData {
  const _EventDragData({required this.event, required this.fromDay});

  final CalendaEventAdapter event;
  final DateTime fromDay;
}

class _AllocationDragData extends _CalendarDragData {
  const _AllocationDragData({required this.item, required this.fromDay});

  final TaskAllocationCalendarItem item;
  final DateTime fromDay;
}

class _MonthBoard extends StatelessWidget {
  const _MonthBoard({
    required this.days,
    required this.browse,
    required this.today,
    required this.now,
    required this.model,
    required this.calendars,
    required this.strings,
    required this.fill,
    required this.onSelect,
    required this.onEnterDay,
    required this.onOpenEvent,
    required this.onOpenTodo,
  });

  final List<DateTime> days;
  final DateTime browse;
  final DateTime today;
  final DateTime now;
  final _CalendarModel model;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final bool fill;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onEnterDay;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final weeks = <List<DateTime>>[
      for (var index = 0; index < days.length; index += 7)
        days.sublist(index, math.min(index + 7, days.length)),
    ];
    final header = Row(
      children: [
        for (var weekday = 1; weekday <= 7; weekday++)
          Expanded(
            child: Container(
              height: 27,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(
                  left: weekday > 1
                      ? BorderSide(color: ds.line)
                      : BorderSide.none,
                  bottom: BorderSide(color: ds.line),
                ),
              ),
              child: Text(
                context.r9Desktop
                    ? strings.weekdayColumn(weekday)
                    : strings.weekdayNarrow(weekday),
                style: R9Type.micro.copyWith(
                  fontSize: 10.5,
                  letterSpacing: 0.6,
                  color: ds.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );

    Widget weekRow(List<DateTime> week) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var index = 0; index < week.length; index++)
            Expanded(
              child: _MonthCell(
                day: week[index],
                browse: browse,
                today: today,
                now: now,
                digest: model.day(week[index]),
                calendars: calendars,
                strings: strings,
                showText: context.r9Desktop,
                borderLeft: index > 0,
                onSelect: onSelect,
                onEnterDay: onEnterDay,
                onOpenEvent: onOpenEvent,
                onOpenTodo: onOpenTodo,
              ),
            ),
        ],
      );
    }

    if (fill) {
      return LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            children: [
              header,
              Expanded(
                child: Column(
                  children: [
                    for (final week in weeks) Expanded(child: weekRow(week)),
                  ],
                ),
              ),
            ],
          );
        },
      );
    }

    return Column(
      children: [
        // Mobile: `mobile.js mobileMonth()` draws a compact dot grid — centred
        // numbers, no rules, 52px rounded cells — instead of the desktop table.
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
          child: Row(
            children: [
              for (var weekday = 1; weekday <= 7; weekday++)
                Expanded(
                  child: Center(
                    child: Text(
                      strings.weekdayNarrow(weekday),
                      style: R9Type.micro.copyWith(
                        fontSize: 10,
                        color: ds.muted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Column(
            children: [
              for (final week in weeks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    children: [
                      for (var index = 0; index < week.length; index++)
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(left: index == 0 ? 0 : 2),
                            child: _MonthCell(
                              day: week[index],
                              browse: browse,
                              today: today,
                              now: now,
                              digest: model.day(week[index]),
                              calendars: calendars,
                              strings: strings,
                              showText: false,
                              compact: true,
                              borderLeft: false,
                              onSelect: onSelect,
                              onEnterDay: onEnterDay,
                              onOpenEvent: onOpenEvent,
                              onOpenTodo: onOpenTodo,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MonthCell extends StatelessWidget {
  const _MonthCell({
    required this.day,
    required this.browse,
    required this.today,
    required this.now,
    required this.digest,
    required this.calendars,
    required this.strings,
    required this.showText,
    required this.borderLeft,
    required this.onSelect,
    required this.onEnterDay,
    required this.onOpenEvent,
    required this.onOpenTodo,
    this.compact = false,
  });

  final DateTime day;
  final DateTime browse;
  final DateTime today;
  final DateTime now;
  final _DayDigest digest;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final bool showText;
  final bool borderLeft;

  /// Phone month grid: `mobile.js` `.mmc` — a 52px rounded tile with a centred
  /// number and up to three dots underneath, instead of the ruled table cell.
  final bool compact;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onEnterDay;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final isSelected = r9SameDay(day, browse);
    final isToday = r9SameDay(day, today);
    final outside = day.month != browse.month;
    // The prototype suppresses an outside-month cell's content: a neighbouring
    // month's blocks belong to its own page, not as faint noise here.
    final entries = outside ? const <_MonthEntry>[] : _entries(context);
    if (compact) {
      return _compactCell(context, entries, outside, isSelected, isToday);
    }
    final number = Text(
      '${day.day}',
      style: R9Type.meta.copyWith(
        fontSize: 12,
        height: showText ? 1.2 : null,
        fontWeight: isToday ? FontWeight.w600 : FontWeight.w500,
        color: outside
            ? ds.faint
            : isToday
            ? ds.primary
            : ds.ink2,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    final Widget content;
    if (showText) {
      final textScaler = MediaQuery.textScalerOf(context);
      final entryHeight = math.max(15.0, textScaler.scale(10.5) * 1.25 + 2);
      final moreStyle = R9Type.micro.copyWith(
        fontSize: 9.5,
        height: 1.2,
        color: ds.muted,
      );
      // Reserve extra line-height headroom so CJK fallback metrics do not
      // trigger fractional subpixel overflows inside the cell.
      final moreHeight = textScaler.scale(9.5) * 1.4 + 2;
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          number,
          const SizedBox(height: 2),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final available = constraints.maxHeight;
                if (available <= 0 || entries.isEmpty) {
                  return const SizedBox.shrink();
                }
                final maxRows = math.min(3, entries.length);
                final fitsAll =
                    entries.length <= 3 &&
                    maxRows * entryHeight <= available + 0.01;
                final visibleCount = fitsAll
                    ? entries.length
                    : available < moreHeight
                    ? 0
                    : ((available - moreHeight) / entryHeight).floor().clamp(
                        0,
                        3,
                      );
                final hiddenCount = entries.length - visibleCount;
                if (visibleCount == 0 && available < moreHeight) {
                  return const SizedBox.shrink();
                }
                return ClipRect(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in entries.take(visibleCount))
                        _MonthTextEntry(entry: entry, rowHeight: entryHeight),
                      if (hiddenCount > 0)
                        Padding(
                          padding: const EdgeInsets.only(left: 6, top: 1),
                          child: Text(
                            strings.moreCount(hiddenCount),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: moreStyle,
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          number,
          const Spacer(),
          if (entries.isNotEmpty)
            Wrap(
              spacing: 3,
              children: [
                for (final entry in entries.take(3))
                  Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: entry.color,
                      shape: entry.kind == _MonthEntryKind.due
                          ? BoxShape.rectangle
                          : BoxShape.circle,
                    ),
                  ),
              ],
            ),
        ],
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onSelect(day),
      onDoubleTap: () => onEnterDay(day),
      child: Stack(
        children: [
          // The cell is a grid track, so its surface and rules have to paint
          // edge to edge; a loose Stack child would shrink to the text width.
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: isSelected
                    ? ds.surface
                    : outside
                    ? ds.surface2
                    : Colors.transparent,
                border: Border(
                  left: borderLeft
                      ? BorderSide(color: ds.line)
                      : BorderSide.none,
                  bottom: BorderSide(color: ds.line),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Padding(
              padding: showText
                  ? const EdgeInsets.fromLTRB(5, 2, 5, 2)
                  : const EdgeInsets.fromLTRB(5, 3, 5, 4),
              child: content,
            ),
          ),
          if (isSelected)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: ds.ink, width: 2),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// `mobile.js` `.mmc`: centred number, a dot row underneath, rounded tile
  /// with an ink border when selected and the accent number for today.
  Widget _compactCell(
    BuildContext context,
    List<_MonthEntry> entries,
    bool outside,
    bool isSelected,
    bool isToday,
  ) {
    final ds = context.r9;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onSelect(day),
      onDoubleTap: () => onEnterDay(day),
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          color: isSelected ? ds.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: isSelected
                ? (isToday ? ds.primary : ds.ink)
                : Colors.transparent,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${day.day}',
              style: R9Type.meta.copyWith(
                fontSize: 13.5,
                fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
                color: outside
                    ? ds.faint
                    : isToday
                    ? ds.primary
                    : ds.ink,
                height: 1.2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              height: 4,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // `mobile.js .mmc-dots i` is deliberately uniform — the phone
                  // grid shows how busy a day is, not which calendar owns it.
                  for (var index = 0; index < entries.take(3).length; index++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Container(
                        width: 3.5,
                        height: 3.5,
                        decoration: BoxDecoration(
                          color: isSelected ? ds.ink2 : ds.faint,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  if (entries.isEmpty)
                    // Keep the row's height so every tile is identical.
                    const SizedBox(width: 3.5, height: 3.5),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<_MonthEntry> _entries(BuildContext context) {
    final out = <_MonthEntry>[];
    for (final event in digest.allDayEvents) {
      out.add(
        _MonthEntry(
          kind: _MonthEntryKind.allDay,
          title: event.title,
          color: _eventColor(event, calendars, context),
          startMin: 0,
          time: '',
          hasClock: false,
          overdue: false,
          onTap: () => onOpenEvent(event),
        ),
      );
    }
    for (final event in digest.timedEvents) {
      final start = event.start.isBefore(day) ? day : event.start;
      // Every timed entry on a cell — event or plan — prints the same clock,
      // so the month grid never implies that one kind of block has no time.
      out.add(
        _MonthEntry(
          kind: _MonthEntryKind.event,
          title: event.title,
          color: _eventColor(event, calendars, context),
          startMin: r9Minutes(start),
          time: strings.clock(start),
          hasClock: true,
          overdue: false,
          onTap: () => onOpenEvent(event),
        ),
      );
    }
    for (final item in digest.allocations) {
      final rawStart = item.allocation.startAt.toLocal();
      final start = rawStart.isBefore(day) ? day : rawStart;
      out.add(
        _MonthEntry(
          kind: _MonthEntryKind.allocation,
          title: item.todo.summary,
          color: r9CalendarColor(calendars, item.todo.calendarId, context),
          startMin: r9Minutes(start),
          time: strings.clock(start),
          hasClock: true,
          overdue: false,
          onTap: () => onOpenTodo(item.todo, item.allocation.occurrenceId),
        ),
      );
    }
    // E05: a deadline is a property of the to-do, not of the browsed date. The
    // month cell marks only real timed blocks; deadlines live in the agenda
    // beside it and in the Day/Week rails.
    out.sort((a, b) {
      final rank = a.rank.compareTo(b.rank);
      if (rank != 0) return rank;
      final minute = a.startMin.compareTo(b.startMin);
      if (minute != 0) return minute;
      return a.title.compareTo(b.title);
    });
    return out;
  }
}

enum _MonthEntryKind { allDay, event, allocation, due }

class _MonthEntry {
  const _MonthEntry({
    required this.kind,
    required this.title,
    required this.color,
    required this.startMin,
    required this.time,
    required this.hasClock,
    required this.overdue,
    required this.onTap,
  });

  final _MonthEntryKind kind;
  final String title;
  final Color color;
  final int startMin;
  final String time;
  final bool hasClock;
  final bool overdue;
  final VoidCallback onTap;

  int get rank {
    if (kind == _MonthEntryKind.allDay) return 0;
    if (!hasClock) return 2;
    return 1;
  }
}

class _MonthTextEntry extends StatelessWidget {
  const _MonthTextEntry({required this.entry, this.rowHeight = 15});

  final _MonthEntry entry;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    // calendar.js `.mcel`: an event is a 2px solid bar + title; an allocation
    // is a 2px dashed bar + plan dot + "12:00 title" in one run; a due marker
    // is a filled square. The title and clock share the line, so the clock is
    // never squeezed into a fixed column (it used to clip to "12:0").
    final isDue = entry.kind == _MonthEntryKind.due;
    final isAllocation = entry.kind == _MonthEntryKind.allocation;
    final text = entry.time.isEmpty
        ? entry.title
        : '${entry.time} ${entry.title}';
    final color = entry.overdue
        ? ds.danger
        : isDue
        ? ds.warn
        : isAllocation
        ? ds.muted
        : ds.ink2;
    return InkWell(
      onTap: entry.onTap,
      child: SizedBox(
        height: rowHeight,
        child: Row(
          children: [
            if (isDue)
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(left: 6, right: 3),
                decoration: BoxDecoration(
                  color: entry.color,
                  borderRadius: BorderRadius.circular(1),
                ),
              )
            else if (isAllocation) ...[
              // `.mcel.alloc`: a 2px dashed left edge in the calendar's colour,
              // then the hollow square, then "12:00 title".
              Container(
                width: 2,
                height: 11,
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(color: entry.color, width: 2),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              // A plan is time set aside, not a completion control: a filled
              // dot in the calendar's colour reads as a point in the day. The
              // old hollow square was the unchecked-checkbox shape and made
              // planned work look like an unfinished to-do.
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: entry.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 4),
            ] else ...[
              const SizedBox(width: 6),
              Container(
                width: 2,
                height: 10,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: entry.color,
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
            ],
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: R9Type.micro.copyWith(
                  fontSize: isAllocation ? 10 : 10.5,
                  color: color,
                  fontWeight: isDue ? FontWeight.w500 : FontWeight.w400,
                  fontFeatures: isAllocation
                      ? const [FontFeature.tabularFigures()]
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.days,
    required this.browse,
    required this.today,
    required this.model,
    required this.strings,
    required this.onSelect,
    required this.onEnterDay,
  });

  final List<DateTime> days;
  final DateTime browse;
  final DateTime today;
  final _CalendarModel model;
  final R9CalendarStrings strings;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<DateTime> onEnterDay;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      decoration: BoxDecoration(
        color: ds.bg,
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      child: Row(
        children: [
          for (final day in days)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelect(day),
                onDoubleTap: () => onEnterDay(day),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 1),
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  decoration: BoxDecoration(
                    color: r9SameDay(day, browse)
                        ? ds.surface
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                    border: Border.all(
                      color: r9SameDay(day, browse)
                          ? ds.line
                          : Colors.transparent,
                    ),
                  ),
                  child: Column(
                    children: [
                      Text(
                        r9SameDay(day, today)
                            ? strings.today
                            : strings.weekdayShort(day),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: R9Type.micro.copyWith(
                          fontSize: 10,
                          color: ds.muted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${day.day}',
                        style: R9Type.rowTitle.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: r9SameDay(day, today) ? ds.primary : ds.ink2,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 3),
                      // mobile.js `.mwk .wmk`: a 12×3 rounded content bar
                      // (faint, accent when selected), not a 4px dot.
                      Container(
                        width: 12,
                        height: 3,
                        decoration: BoxDecoration(
                          color: model.day(day).isEmpty
                              ? Colors.transparent
                              : r9SameDay(day, browse)
                              ? ds.primary
                              : ds.faint,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _TimeGrid extends StatefulWidget {
  const _TimeGrid({
    super.key,
    required this.storageKey,
    required this.days,
    required this.browse,
    required this.today,
    required this.now,
    required this.model,
    required this.calendars,
    required this.strings,
    required this.onSelectDay,
    required this.onOpenEvent,
    required this.onOpenTodo,
    required this.onSlot,
    required this.onDrop,
    required this.onResize,
  });

  /// Persists the time grid's vertical scroll offset across page switches
  /// (leaving Calendar for another view and returning). It is scoped to the
  /// shown period so a new week or day still starts at [_TimeGridState
  /// ._initialOffset].
  final PageStorageKey<String> storageKey;

  /// Mobile Week draws a 7-day strip that already names the selected day, so
  /// the single-day grid below it drops its own header (`mobile.js` prints one
  /// `.m-day-head`, not two).
  final List<DateTime> days;
  final DateTime browse;
  final DateTime today;
  final DateTime now;
  final _CalendarModel model;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final ValueChanged<DateTime> onSelectDay;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;
  final void Function(DateTime day, DateTime start, DateTime end) onSlot;
  final Future<void> Function(Object data, DateTime day, int minute) onDrop;
  final Future<void> Function(_GridSegment segment, DateTime day, int endMin)
  onResize;

  @override
  State<_TimeGrid> createState() => _TimeGridState();
}

class _TimeGridState extends State<_TimeGrid> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ScrollController(initialScrollOffset: _initialOffset());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// R13 P2-2: never decide the initial scroll by the wall clock. After
  /// midnight `now.hour - 2` clamped to 0 leaves an empty 00:00–08:00 screen
  /// even with a 09:00 event; instead scroll to one hour before the earliest
  /// non-all-day event or planned execution on the shown days, or 08:00 when
  /// there is none. The current-time line stays visible on the grid itself.
  double _initialOffset() {
    int? earliest;
    for (final day in widget.days) {
      final digest = widget.model.day(day);
      for (final event in digest.events) {
        if (event.isAllDay) continue;
        final start = event.start.isBefore(day) ? day : event.start;
        earliest = earliest == null
            ? start.hour
            : math.min(earliest, start.hour);
      }
      for (final item in digest.allocations) {
        final rawStart = item.allocation.startAt.toLocal();
        final start = rawStart.isBefore(day) ? day : rawStart;
        earliest = earliest == null
            ? start.hour
            : math.min(earliest, start.hour);
      }
    }
    final hour = earliest == null ? 8 : math.max(0, earliest - 1);
    return hour * _hourHeight;
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final gutter = context.r9Desktop ? R9Size.timeGutter : _mobileGutter;
    final hasLane = widget.days.any((day) {
      final digest = widget.model.day(day);
      return digest.allDayEvents.isNotEmpty;
    });
    final header = Row(
      children: [
        SizedBox(width: gutter),
        for (var index = 0; index < widget.days.length; index++)
          Expanded(
            child: _GridDayHead(
              day: widget.days[index],
              browse: widget.browse,
              today: widget.today,
              strings: widget.strings,
              borderLeft: index > 0,
              onTap: () => widget.onSelectDay(widget.days[index]),
            ),
          ),
      ],
    );

    return Column(
      children: [
        Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: ds.line)),
          ),
          child: header,
        ),
        if (hasLane)
          _AllDayLane(
            days: widget.days,
            today: widget.today,
            now: widget.now,
            model: widget.model,
            calendars: widget.calendars,
            strings: widget.strings,
            gutter: gutter,
            onOpenEvent: widget.onOpenEvent,
            onOpenTodo: widget.onOpenTodo,
          ),
        Expanded(
          child: SingleChildScrollView(
            key: widget.storageKey,
            controller: _controller,
            child: SizedBox(
              height: 24 * _hourHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: gutter,
                    child: _HourGutter(strings: widget.strings),
                  ),
                  for (var index = 0; index < widget.days.length; index++)
                    Expanded(
                      child: _DayColumn(
                        key: ValueKey(
                          'column-${widget.days[index].millisecondsSinceEpoch}',
                        ),
                        day: widget.days[index],
                        today: widget.today,
                        now: widget.now,
                        digest: widget.model.day(widget.days[index]),
                        calendars: widget.calendars,
                        strings: widget.strings,
                        showDueTitle: widget.days.length == 1,
                        borderLeft: index > 0,
                        onOpenEvent: widget.onOpenEvent,
                        onOpenTodo: widget.onOpenTodo,
                        onSlot: widget.onSlot,
                        onDrop: widget.onDrop,
                        onResize: widget.onResize,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _GridDayHead extends StatelessWidget {
  const _GridDayHead({
    required this.day,
    required this.browse,
    required this.today,
    required this.strings,
    required this.borderLeft,
    required this.onTap,
  });

  final DateTime day;
  final DateTime browse;
  final DateTime today;
  final R9CalendarStrings strings;
  final bool borderLeft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final isToday = r9SameDay(day, today);
    final isSelected = r9SameDay(day, browse);
    return Container(
      height: 48,
      decoration: BoxDecoration(
        // calendar.js `.g-col`: only the *selected* column gets a surface
        // fill; today is marked by the accent number alone (`.g-col.today .d`),
        // never by a tinted header.
        color: isSelected ? ds.surface : Colors.transparent,
        border: Border(
          left: borderLeft ? BorderSide(color: ds.lineSoft) : BorderSide.none,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              // calendar.js `.g-col .n` always prints `周X`; “今天” belongs to
              // the phone strip (`mobile.js` `.mwk .n`), not the grid header.
              strings.weekdayColumn(day.weekday),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.micro.copyWith(fontSize: 10.5, color: ds.muted),
            ),
            const SizedBox(height: 1),
            Text(
              '${day.day}',
              style: R9Type.rowTitle.copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: isToday ? ds.primary : ds.ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HourGutter extends StatelessWidget {
  const _HourGutter({required this.strings});

  final R9CalendarStrings strings;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        for (var hour = 0; hour < 24; hour++)
          Positioned(
            top: hour * _hourHeight - 6,
            left: 0,
            right: 8,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text(
                strings.clockMinutes(hour * 60),
                maxLines: 1,
                style: R9Type.gutter.copyWith(
                  fontSize: 10.5,
                  color: ds.muted,
                  height: 1,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AllDayLane extends StatelessWidget {
  const _AllDayLane({
    required this.days,
    required this.today,
    required this.now,
    required this.model,
    required this.calendars,
    required this.strings,
    required this.gutter,
    required this.onOpenEvent,
    required this.onOpenTodo,
  });

  final List<DateTime> days;
  final DateTime today;
  final DateTime now;
  final _CalendarModel model;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final double gutter;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final hasAllDay = days.any((day) => model.day(day).allDayEvents.isNotEmpty);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: gutter,
            child: Padding(
              padding: const EdgeInsets.only(right: 8, top: 2),
              child: Align(
                alignment: Alignment.topRight,
                child: Text(
                  hasAllDay ? strings.allDay : strings.deadline,
                  maxLines: 1,
                  style: R9Type.micro.copyWith(fontSize: 9.5, color: ds.muted),
                ),
              ),
            ),
          ),
          for (final day in days) Expanded(child: _dayCell(context, day)),
        ],
      ),
    );
  }

  Widget _dayCell(BuildContext context, DateTime day) {
    final ds = context.r9;
    final digest = model.day(day);
    final items = <Widget>[
      for (final event in digest.allDayEvents)
        _AllDayChip(
          event: event,
          calendars: calendars,
          strings: strings,
          expand: true,
          onTap: () => onOpenEvent(event),
        ),
    ];
    final shown = items.take(3).toList();
    final more = items.length - shown.length;
    return Padding(
      padding: const EdgeInsets.only(right: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in shown)
            Padding(padding: const EdgeInsets.only(bottom: 2), child: item),
          if (more > 0)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                strings.moreCount(more),
                maxLines: 1,
                style: R9Type.micro.copyWith(fontSize: 9.5, color: ds.muted),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({
    super.key,
    required this.day,
    required this.today,
    required this.now,
    required this.digest,
    required this.calendars,
    required this.strings,
    required this.showDueTitle,
    required this.borderLeft,
    required this.onOpenEvent,
    required this.onOpenTodo,
    required this.onSlot,
    required this.onDrop,
    required this.onResize,
  });

  final DateTime day;
  final DateTime today;
  final DateTime now;
  final _DayDigest digest;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final bool showDueTitle;
  final bool borderLeft;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;
  final void Function(DateTime day, DateTime start, DateTime end) onSlot;
  final Future<void> Function(Object data, DateTime day, int minute) onDrop;
  final Future<void> Function(_GridSegment segment, DateTime day, int endMin)
  onResize;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final dayStart = r9Day(day);
    final segments = _segments(context, dayStart);
    _layout(segments);
    final isToday = r9SameDay(day, today);
    final nowMin = r9Minutes(now);

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final minutes = _snap(
                    details.localPosition.dy / _hourHeight * 60,
                    30,
                  ).clamp(0, 23 * 60);
                  final start = dayStart.add(Duration(minutes: minutes));
                  onSlot(dayStart, start, start.add(const Duration(hours: 1)));
                },
                child: const SizedBox.expand(),
              ),
            ),
            // Grid lines and the column border are decoration: without
            // IgnorePointer they win the hit test along their 1px band and
            // swallow slot taps, leaving a dead stripe every hour.
            for (var hour = 0; hour < 24; hour++)
              Positioned(
                top: hour * _hourHeight,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Container(height: 1, color: ds.lineSoft),
                ),
              ),
            if (borderLeft)
              Positioned(
                top: 0,
                bottom: 0,
                left: 0,
                width: 1,
                child: IgnorePointer(child: ColoredBox(color: ds.line)),
              ),
            for (final segment in segments)
              Positioned(
                top: segment.startMin / 60 * _hourHeight,
                left: segment.lane * (width / segment.lanes) + 2,
                width: math.max(8, width / segment.lanes - 4),
                height: math.max(
                  18,
                  (segment.endMin - segment.startMin) / 60 * _hourHeight - 2,
                ),
                child: _buildBlock(
                  context: context,
                  segment: segment,
                  width: math.max(8, width / segment.lanes - 4),
                ),
              ),
            for (final due in digest.timedDues)
              Positioned(
                top: due.startMin / 60 * _hourHeight,
                left: 0,
                right: 0,
                child: _DueLine(
                  label: showDueTitle
                      ? '${strings.clock(due.at)} ${due.todo.summary}'
                      : strings.clock(due.at),
                  tone: due.isOverdue(today, now) ? ds.danger : ds.warn,
                ),
              ),
            if (isToday)
              Positioned(
                top: nowMin / 60 * _hourHeight,
                left: 0,
                right: 0,
                child: _NowLine(now: now, strings: strings),
              ),
          ],
        );
      },
    );

    return DragTarget<Object>(
      onWillAcceptWithDetails: (details) => true,
      onAcceptWithDetails: (details) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final local = box.globalToLocal(details.offset);
        final minutes = _snap(
          local.dy / _hourHeight * 60,
          15,
        ).clamp(0, 23 * 60 + 45);
        onDrop(details.data, dayStart, minutes);
      },
      builder: (context, candidate, rejected) {
        final hot = candidate.isNotEmpty;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: hot ? ds.primary.withValues(alpha: 0.05) : null,
          ),
          child: content,
        );
      },
    );
  }

  List<_GridSegment> _segments(BuildContext context, DateTime dayStart) {
    final dayEnd = r9AddDays(dayStart, 1);
    final out = <_GridSegment>[];
    for (final event in digest.events) {
      if (event.isAllDay) continue;
      final start = event.start.isBefore(dayStart) ? dayStart : event.start;
      final end = event.end.isAfter(dayEnd) ? dayEnd : event.end;
      if (!end.isAfter(start)) continue;
      out.add(
        _GridSegment(
          event: event,
          allocation: null,
          startMin: start.difference(dayStart).inMinutes,
          endMin: end.difference(dayStart).inMinutes,
          color: _eventColor(event, calendars, context),
          title: event.title,
          canDrag:
              !event.isExternal &&
              r9SameDay(event.start, dayStart) &&
              (event.rrule == null || event.rrule!.isEmpty),
        ),
      );
    }
    for (final item in digest.allocations) {
      final rawStart = item.allocation.startAt.toLocal();
      final rawEnd = item.allocation.endAt.toLocal();
      final start = rawStart.isBefore(dayStart) ? dayStart : rawStart;
      final end = rawEnd.isAfter(dayEnd) ? dayEnd : rawEnd;
      if (!end.isAfter(start)) continue;
      out.add(
        _GridSegment(
          event: null,
          allocation: item,
          startMin: start.difference(dayStart).inMinutes,
          endMin: end.difference(dayStart).inMinutes,
          color: r9CalendarColor(calendars, item.todo.calendarId, context),
          title: item.todo.summary,
          canDrag: r9SameDay(rawStart, dayStart),
        ),
      );
    }
    out.sort((a, b) => a.startMin.compareTo(b.startMin));
    return out;
  }

  Widget _buildBlock({
    required BuildContext context,
    required _GridSegment segment,
    required double width,
  }) {
    final height = math.max(
      18.0,
      (segment.endMin - segment.startMin) / 60 * _hourHeight - 2,
    );
    final block = _TimeBlock(
      segment: segment,
      width: width,
      height: height,
      strings: strings,
      calendarName: _eventCalendarName(
        segment.event,
        calendars,
        _calendarIdOf(segment),
        strings,
      ),
      onTap: () {
        final event = segment.event;
        if (event != null) {
          onOpenEvent(event);
          return;
        }
        final allocation = segment.allocation;
        if (allocation != null) {
          onOpenTodo(allocation.todo, allocation.allocation.occurrenceId);
        }
      },
    );
    final resizable =
        segment.event == null ||
        (!segment.event!.isExternal &&
            (segment.event!.rrule == null || segment.event!.rrule!.isEmpty));
    final withHandle = resizable
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: block),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 12,
                child: _ResizeHandle(
                  startMin: segment.startMin,
                  endMin: segment.endMin,
                  strings: strings,
                  onCommit: (endMin) => onResize(segment, day, endMin),
                ),
              ),
            ],
          )
        : block;
    if (!segment.canDrag) return withHandle;
    final data = segment.event != null
        ? _EventDragData(event: segment.event!, fromDay: day)
        : _AllocationDragData(item: segment.allocation!, fromDay: day);
    return _DragSource(
      data: data,
      feedback: _DragFeedback(
        title: segment.title,
        color: segment.color,
        plan: segment.allocation != null,
      ),
      child: withHandle,
    );
  }

  int? _calendarIdOf(_GridSegment segment) {
    final event = segment.event;
    if (event != null) return event.calendarId;
    return segment.allocation?.todo.calendarId;
  }
}

class _GridSegment {
  _GridSegment({
    required this.event,
    required this.allocation,
    required this.startMin,
    required this.endMin,
    required this.color,
    required this.title,
    required this.canDrag,
  });

  final CalendaEventAdapter? event;
  final TaskAllocationCalendarItem? allocation;
  final int startMin;
  final int endMin;
  final Color color;
  final String title;
  final bool canDrag;
  int lane = 0;
  int lanes = 1;
}

/// The prototype's overlap-lane packing: a cluster of overlapping blocks is
/// assigned the smallest free lane, then every member of the cluster reports
/// the cluster's lane count so widths stay equal.
void _layout(List<_GridSegment> blocks) {
  final items = [...blocks]
    ..sort((a, b) {
      final start = a.startMin.compareTo(b.startMin);
      if (start != 0) return start;
      return b.endMin.compareTo(a.endMin);
    });
  var cluster = <_GridSegment>[];
  var clusterEnd = -1;

  void flush() {
    if (cluster.isEmpty) return;
    final laneEnds = <int>[];
    for (final item in cluster) {
      var lane = laneEnds.indexWhere((end) => end <= item.startMin);
      if (lane < 0) {
        lane = laneEnds.length;
        laneEnds.add(item.endMin);
      } else {
        laneEnds[lane] = item.endMin;
      }
      item.lane = lane;
    }
    final lanes = laneEnds.length;
    for (final item in cluster) {
      item.lanes = lanes;
    }
    cluster = [];
    clusterEnd = -1;
  }

  for (final item in items) {
    if (cluster.isNotEmpty && item.startMin >= clusterEnd) flush();
    cluster.add(item);
    clusterEnd = math.max(clusterEnd, item.endMin);
  }
  flush();
}

class _TimeBlock extends StatelessWidget {
  const _TimeBlock({
    required this.segment,
    required this.width,
    required this.height,
    required this.strings,
    required this.calendarName,
    required this.onTap,
  });

  final _GridSegment segment;
  final double width;
  final double height;
  final R9CalendarStrings strings;
  final String calendarName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final textScaler = MediaQuery.textScalerOf(context);
    final isPlan = segment.allocation != null;
    final compact = width < 64;
    final titleFontSize = compact ? 9.5 : 10.5;
    final borderVertical = isPlan ? 2.0 : 0.0;
    final innerHeight = math.max(0.0, height - borderVertical);
    final topPad = innerHeight < 24 ? 0.0 : (innerHeight < 34 ? 2.0 : 3.0);
    final bottomPad = innerHeight < 24 ? 0.0 : 2.0;
    final availContentHeight = math.max(0.0, innerHeight - topPad - bottomPad);
    final scaledTitleH = textScaler.scale(titleFontSize) * 1.3;
    final scaledMetaH = textScaler.scale(9.5) * 1.3;
    final showMeta =
        height >= 32 && availContentHeight >= scaledTitleH + 1 + scaledMetaH;
    final showCalendar = width >= 140 && !compact;
    final time = strings.timeRangeMinutes(segment.startMin, segment.endMin);
    final meta = isPlan
        ? '${strings.plan} · ${showCalendar ? '$calendarName · ' : ''}$time'
        : '${showCalendar ? '$calendarName · ' : ''}$time';
    final titleStyle = R9Type.micro.copyWith(
      fontSize: titleFontSize,
      fontWeight: FontWeight.w600,
      height: showMeta ? 1.25 : 1.15,
      color: ds.ink,
    );
    final metaStyle = R9Type.micro.copyWith(
      fontSize: 9.5,
      height: 1.25,
      color: ds.muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final title = Text(
      segment.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final titleRow = isPlan
        ? Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  border: Border.all(color: segment.color, width: 1.2),
                  borderRadius: BorderRadius.circular(1),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(child: title),
            ],
          )
        : title;
    final content = Padding(
      padding: EdgeInsets.fromLTRB(isPlan ? 4 : 6, topPad, 4, bottomPad),
      child: showMeta
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                titleRow,
                const SizedBox(height: 1),
                Text(
                  meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: metaStyle,
                ),
              ],
            )
          : Align(alignment: Alignment.centerLeft, child: titleRow),
    );
    final Widget body;
    if (isPlan) {
      body = R9DashedBorder(
        color: segment.color.withValues(alpha: 0.55),
        radius: ds.r(R9Size.r5),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: ds.surface,
            borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
            border: Border(left: BorderSide(color: segment.color, width: 2)),
          ),
          child: content,
        ),
      );
    } else {
      body = Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: segment.color.withValues(alpha: context.r9Dark ? 0.24 : 0.10),
          borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
          border: Border(left: BorderSide(color: segment.color, width: 3)),
        ),
        child: content,
      );
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
      child: body,
    );
  }
}

/// Bottom-edge resize grip. It previews the new end time in place, then hands
/// the committed minute to the writer; the block's real height follows the
/// record, not a local copy.
class _ResizeHandle extends StatefulWidget {
  const _ResizeHandle({
    required this.startMin,
    required this.endMin,
    required this.strings,
    required this.onCommit,
  });

  final int startMin;
  final int endMin;
  final R9CalendarStrings strings;
  final ValueChanged<int> onCommit;

  @override
  State<_ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<_ResizeHandle> {
  int? _preview;
  double _dy = 0;

  void _update(double dy) {
    _dy += dy;
    final delta = (_dy / _hourHeight * 60).round();
    final minEnd = math.min(widget.startMin + 15, 24 * 60);
    final next = _snap(widget.endMin + delta, 15).clamp(minEnd, 24 * 60);
    setState(() => _preview = next);
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final preview = _preview;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeUpDown,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (_) {
                _dy = 0;
                setState(() => _preview = widget.endMin);
              },
              onVerticalDragUpdate: (details) => _update(details.delta.dy),
              onVerticalDragEnd: (_) {
                final value = _preview;
                setState(() => _preview = null);
                if (value != null && value != widget.endMin) {
                  widget.onCommit(value);
                }
              },
              onVerticalDragCancel: () => setState(() => _preview = null),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  height: 3,
                  decoration: BoxDecoration(
                    color: ds.line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (preview != null)
          Positioned(
            left: 0,
            right: 0,
            // Place the preview capsule just below the block edge so it does
            // not cover the time text inside short blocks; flip above near 24:00.
            top: widget.endMin >= 23 * 60 + 30 ? null : 14,
            bottom: widget.endMin >= 23 * 60 + 30 ? 14 : null,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: ds.surface,
                    border: Border.all(color: ds.line),
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                  ),
                  child: Text(
                    widget.strings.timeRangeMinutes(widget.startMin, preview),
                    style: R9Type.micro.copyWith(fontSize: 9.5, color: ds.ink2),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DragSource extends StatefulWidget {
  const _DragSource({
    required this.data,
    required this.feedback,
    required this.child,
  });

  final _CalendarDragData data;
  final Widget feedback;
  final Widget child;

  @override
  State<_DragSource> createState() => _DragSourceState();
}

class _DragSourceState extends State<_DragSource> {
  int? _activePointer;
  bool _dragging = false;
  bool _listeningKey = false;

  void _registerKeyHandler() {
    if (_listeningKey) return;
    HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    _listeningKey = true;
  }

  void _unregisterKeyHandler() {
    if (!_listeningKey) return;
    HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    _listeningKey = false;
  }

  bool _handleKeyEvent(KeyEvent event) {
    if (!_dragging) return false;
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _cancelDrag();
      // Consume Escape so overlays like _DrawerDismissHost stay open.
      return true;
    }
    return false;
  }

  void _onDragStarted() {
    _dragging = true;
    _registerKeyHandler();
  }

  void _onDragFinished() {
    _dragging = false;
    _unregisterKeyHandler();
  }

  void _cancelDrag() {
    final pointer = _activePointer;
    _activePointer = null;
    _dragging = false;
    _unregisterKeyHandler();
    if (pointer != null) {
      GestureBinding.instance.cancelPointer(pointer);
    }
  }

  @override
  void dispose() {
    _unregisterKeyHandler();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final feedbackWidget = Material(
      type: MaterialType.transparency,
      child: Transform.translate(
        offset: const Offset(-72, -18),
        child: widget.feedback,
      ),
    );
    if (context.r9Desktop) {
      return Listener(
        onPointerDown: (event) => _activePointer = event.pointer,
        onPointerUp: (event) {
          if (_activePointer == event.pointer) _activePointer = null;
        },
        onPointerCancel: (event) {
          if (_activePointer == event.pointer) _activePointer = null;
        },
        child: Draggable<_CalendarDragData>(
          data: widget.data,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: feedbackWidget,
          childWhenDragging: Opacity(opacity: 0.35, child: widget.child),
          onDragStarted: _onDragStarted,
          onDragEnd: (_) => _onDragFinished(),
          onDraggableCanceled: (_, _) => _onDragFinished(),
          onDragCompleted: _onDragFinished,
          child: widget.child,
        ),
      );
    }
    return LongPressDraggable<_CalendarDragData>(
      data: widget.data,
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: feedbackWidget,
      childWhenDragging: Opacity(opacity: 0.35, child: widget.child),
      child: widget.child,
    );
  }
}

class _DragFeedback extends StatelessWidget {
  const _DragFeedback({
    required this.title,
    required this.color,
    required this.plan,
  });

  final String title;
  final Color color;
  final bool plan;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      width: 144,
      height: 34,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
      decoration: BoxDecoration(
        color: ds.surface,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        border: Border.all(color: ds.line),
        boxShadow: R9Shadows.one(context),
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 18,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(1),
            ),
          ),
          const SizedBox(width: 6),
          if (plan) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                border: Border.all(color: color, width: 1.2),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.micro.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: ds.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NowLine extends StatelessWidget {
  const _NowLine({required this.now, required this.strings});

  final DateTime now;
  final R9CalendarStrings strings;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return IgnorePointer(
      child: SizedBox(
        height: 2,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(height: 2, color: ds.primary),
            ),
            Positioned(
              left: 0,
              top: -2,
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: ds.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              right: 3,
              top: -15,
              child: Container(
                color: ds.bg,
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Text(
                  strings.clock(now),
                  style: R9Type.micro.copyWith(
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: ds.primary,
                    height: 1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DueLine extends StatelessWidget {
  const _DueLine({required this.label, required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return IgnorePointer(
      child: SizedBox(
        height: 14,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(height: 1, color: tone),
            ),
            Positioned(
              right: 2,
              top: -10,
              child: Container(
                color: ds.bg,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(
                    fontSize: 9,
                    color: tone,
                    height: 1,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AllDayChip extends StatelessWidget {
  const _AllDayChip({
    required this.event,
    required this.calendars,
    required this.strings,
    required this.onTap,
    this.expand = false,
  });

  final CalendaEventAdapter event;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final VoidCallback onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final color = _eventColor(event, calendars, context);
    final text = Text(
      event.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: R9Type.micro.copyWith(fontSize: 10.5, color: ds.ink2),
    );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r2)),
      child: Container(
        height: 20,
        padding: const EdgeInsets.only(left: 5, right: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: context.r9Dark ? 0.20 : 0.10),
          borderRadius: BorderRadius.circular(ds.r(R9Size.r2)),
          border: Border(left: BorderSide(color: color, width: 2)),
        ),
        child: Row(
          mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (expand) Expanded(child: text) else Flexible(child: text),
          ],
        ),
      ),
    );
  }
}

class _AgendaPanel extends StatelessWidget {
  const _AgendaPanel({
    required this.day,
    required this.today,
    required this.now,
    required this.digest,
    required this.calendars,
    required this.strings,
    required this.onDayView,
    required this.onOpenEvent,
    required this.onOpenTodo,
    this.hasHiddenCalendars = false,
    this.showDayViewLink = true,
    this.scrollable = true,
  });

  final DateTime day;
  final DateTime today;
  final DateTime now;
  final _DayDigest digest;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final bool hasHiddenCalendars;
  final VoidCallback onDayView;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;

  /// Month's right rail offers “日视图 ›”; the phone Day view already is the
  /// day, so it hides the link.
  final bool showDayViewLink;

  /// The phone Day view hosts the agenda inside its own single page scroll, so
  /// the panel renders its body unwrapped instead of owning a second ListView.
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final entries = _entries(context);
    final chips = <Widget>[
      for (final event in digest.allDayEvents)
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 210),
          child: _AllDayChip(
            event: event,
            calendars: calendars,
            strings: strings,
            onTap: () => onOpenEvent(event),
          ),
        ),
    ];

    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final body = digest.isEmpty
        ? R9EmptyState(
            title: hasHiddenCalendars
                ? (zh ? '当前有已隐藏的日历' : 'Some calendars are hidden')
                : strings.agendaEmptyTitle,
            body: hasHiddenCalendars
                ? (zh
                      ? '这天的部分安排可能位于已隐藏的日历中，可在顶部筛选中重新显示。'
                      : 'Some items for this day may be in hidden calendars. Re-enable them in the calendar filter.')
                : strings.agendaEmptyBody,
            compact: true,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: _timeline(entries),
          );

    return Container(
      color: ds.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 10, 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ds.lineSoft)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // calendar.js `.ag-h` / mobile.js `.m-day-head`: date and
                // weekday sit on one baseline row, never stacked.
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Flexible(
                        child: Text(
                          strings.monthDay(day),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: R9Type.sectionTitle.copyWith(
                            fontSize: 16,
                            color: ds.ink,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        strings.weekdayShort(day),
                        style: R9Type.meta.copyWith(
                          fontSize: 11,
                          color: ds.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                if (showDayViewLink)
                  InkWell(
                    onTap: onDayView,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            strings.dayView,
                            style: R9Type.button.copyWith(color: ds.primary),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.chevron_right,
                            size: 12,
                            color: ds.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (chips.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 108),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Wrap(spacing: 6, runSpacing: 4, children: chips),
              ),
            ),
          if (scrollable)
            Expanded(
              child: ListView(
                // Desktop Month's agenda rail is rebuilt when the user leaves
                // and returns to Calendar; keep its scroll offset per day.
                key: PageStorageKey(
                  'calendar-agenda-${day.millisecondsSinceEpoch}',
                ),
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                children: [body],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: body,
            ),
        ],
      ),
    );
  }

  List<_AgendaEntry> _entries(BuildContext context) {
    final ds = context.r9;
    final out = <_AgendaEntry>[];
    for (final event in digest.timedEvents) {
      final start = event.start.isBefore(day) ? day : event.start;
      final rawEnd = event.end.isAfter(r9AddDays(day, 1))
          ? r9AddDays(day, 1)
          : event.end;
      final startMin = start.difference(day).inMinutes;
      final endMin = rawEnd.difference(day).inMinutes;
      out.add(
        _AgendaEntry(
          kind: _AgendaKind.event,
          title: event.title,
          startMin: startMin,
          time: strings.clockMinutes(startMin),
          meta:
              '${strings.timeRangeMinutes(startMin, endMin)} · '
              '${_eventCalendarName(event, calendars, event.calendarId, strings)}',
          color: _eventColor(event, calendars, context),
          overdue: false,
          onTap: () => onOpenEvent(event),
        ),
      );
    }
    for (final item in digest.allocations) {
      final rawStart = item.allocation.startAt.toLocal();
      final rawEnd = item.allocation.endAt.toLocal();
      final start = rawStart.isBefore(day) ? day : rawStart;
      final end = rawEnd.isAfter(r9AddDays(day, 1))
          ? r9AddDays(day, 1)
          : rawEnd;
      final startMin = start.difference(day).inMinutes;
      final endMin = end.difference(day).inMinutes;
      out.add(
        _AgendaEntry(
          kind: _AgendaKind.allocation,
          title: item.todo.summary,
          startMin: startMin,
          time: strings.clockMinutes(startMin),
          meta:
              '${strings.timeRangeMinutes(startMin, endMin)} · '
              '${strings.plannedExecution}',
          color: r9CalendarColor(calendars, item.todo.calendarId, context),
          overdue: false,
          onTap: () => onOpenTodo(item.todo, item.allocation.occurrenceId),
        ),
      );
    }
    for (final due in digest.timedDues) {
      final overdue = due.isOverdue(today, now);
      out.add(
        _AgendaEntry(
          kind: _AgendaKind.due,
          title: due.todo.summary,
          startMin: due.startMin,
          time: strings.clock(due.at),
          meta: overdue ? strings.overdueOffTimeline : strings.dueOffTimeline,
          color: overdue ? ds.danger : ds.warn,
          overdue: overdue,
          onTap: () => onOpenTodo(due.todo, due.occurrenceId),
        ),
      );
    }
    out.sort((a, b) {
      final minute = a.startMin.compareTo(b.startMin);
      if (minute != 0) return minute;
      final kind = _agendaRank(a.kind).compareTo(_agendaRank(b.kind));
      if (kind != 0) return kind;
      return a.title.compareTo(b.title);
    });
    return out;
  }

  List<Widget> _timeline(List<_AgendaEntry> entries) {
    final out = <Widget>[];
    final isToday = r9SameDay(day, today);
    final nowMin = r9Minutes(now);
    var inserted = false;
    for (final entry in entries) {
      if (isToday && !inserted && entry.startMin > nowMin) {
        out.add(_AgendaNowRow(now: now, strings: strings));
        inserted = true;
      }
      out.add(_AgendaRow(entry: entry));
    }
    if (isToday && !inserted) {
      out.add(_AgendaNowRow(now: now, strings: strings));
    }
    return out;
  }
}

enum _AgendaKind { event, allocation, due }

int _agendaRank(_AgendaKind kind) => switch (kind) {
  _AgendaKind.event => 0,
  _AgendaKind.allocation => 1,
  _AgendaKind.due => 2,
};

class _AgendaEntry {
  const _AgendaEntry({
    required this.kind,
    required this.title,
    required this.startMin,
    required this.time,
    required this.meta,
    required this.color,
    required this.overdue,
    required this.onTap,
  });

  final _AgendaKind kind;
  final String title;
  final int startMin;
  final String time;
  final String meta;
  final Color color;
  final bool overdue;
  final VoidCallback onTap;
}

class _AgendaRow extends StatelessWidget {
  const _AgendaRow({required this.entry});

  final _AgendaEntry entry;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return InkWell(
      onTap: entry.onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: _agendaTimeWidth,
              child: Text(
                entry.time,
                maxLines: 1,
                style: R9Type.gutter.copyWith(
                  fontSize: 11,
                  color: entry.overdue ? ds.danger : ds.muted,
                ),
              ),
            ),
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.only(top: 5, right: 7),
              decoration: _agendaDot(entry.kind, entry.color),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: R9Type.rowTitle.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: entry.overdue ? ds.danger : ds.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: R9Type.micro.copyWith(fontSize: 11, color: ds.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  BoxDecoration _agendaDot(_AgendaKind kind, Color color) {
    return switch (kind) {
      _AgendaKind.event => BoxDecoration(color: color, shape: BoxShape.circle),
      _AgendaKind.allocation => BoxDecoration(
        border: Border.all(color: color, width: 1.4),
        borderRadius: BorderRadius.circular(1),
      ),
      _AgendaKind.due => BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(1),
      ),
    };
  }
}

class _AgendaNowRow extends StatelessWidget {
  const _AgendaNowRow({required this.now, required this.strings});

  final DateTime now;
  final R9CalendarStrings strings;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: _agendaTimeWidth,
            child: Text(
              strings.clock(now),
              maxLines: 1,
              style: R9Type.gutter.copyWith(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: ds.primary,
              ),
            ),
          ),
          Expanded(
            child: Container(
              height: 2,
              decoration: BoxDecoration(
                color: ds.primary.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Color _eventColor(
  CalendaEventAdapter event,
  Map<int, Calendar> calendars,
  BuildContext context,
) => event.color ?? r9CalendarColor(calendars, event.calendarId, context);

String _calendarName(
  Map<int, Calendar> calendars,
  int? id,
  R9CalendarStrings strings,
) => (id == null ? null : calendars[id])?.name ?? strings.calendar;

String _eventCalendarName(
  CalendaEventAdapter? event,
  Map<int, Calendar> calendars,
  int? id,
  R9CalendarStrings strings,
) {
  if (event != null && event.isExternal) {
    return event.externalCalendarName ?? strings.systemCalendarsGroup;
  }
  return _calendarName(calendars, id, strings);
}

int _snap(num minutes, int step) => (minutes / step).round() * step;

/// R13-7 / P2-3: phone Week shows a 7-day grouped overview instead of the
/// single-day agenda used by Day. Each day lists its events, planned work and
/// deadlines (or a “无安排” placeholder); tapping a day selects it and enters
/// the day view.
class _MobileWeekOverview extends StatelessWidget {
  const _MobileWeekOverview({
    required this.days,
    required this.today,
    required this.browse,
    required this.model,
    required this.strings,
    required this.onEnterDay,
  });

  final List<DateTime> days;
  final DateTime today;
  final DateTime browse;
  final _CalendarModel model;
  final R9CalendarStrings strings;
  final ValueChanged<DateTime> onEnterDay;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return ListView(
      key: PageStorageKey(
        'calendar-week-overview-${days.first.millisecondsSinceEpoch}',
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      children: [
        Row(
          children: [
            Text(
              strings.weekOverview,
              style: R9Type.sectionTitle.copyWith(fontSize: 15, color: ds.ink),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                strings.weekOverviewHint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: R9Type.micro.copyWith(color: ds.muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final day in days)
          _MobileWeekDayGroup(
            day: day,
            today: today,
            browse: browse,
            digest: model.day(day),
            strings: strings,
            onTap: () => onEnterDay(day),
          ),
      ],
    );
  }
}

class _MobileWeekDayGroup extends StatelessWidget {
  const _MobileWeekDayGroup({
    required this.day,
    required this.today,
    required this.browse,
    required this.digest,
    required this.strings,
    required this.onTap,
  });

  final DateTime day;
  final DateTime today;
  final DateTime browse;
  final _DayDigest digest;
  final R9CalendarStrings strings;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final isToday = r9SameDay(day, today);
    final isSelected = r9SameDay(day, browse);
    final titles = <String>[
      for (final event in [...digest.allDayEvents, ...digest.timedEvents])
        event.title.trim().isEmpty ? strings.untitledEvent : event.title,
      for (final item in digest.allocations) item.todo.summary,
      for (final due in digest.dues) due.todo.summary,
    ];
    return InkWell(
      key: ValueKey('week-overview-day-${day.millisecondsSinceEpoch}'),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  strings.dayTitleCompact(day),
                  style: R9Type.meta.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: isToday ? ds.primary : ds.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  strings.weekdayShort(day),
                  style: R9Type.micro.copyWith(fontSize: 11, color: ds.muted),
                ),
                const Spacer(),
                if (isSelected)
                  Text(
                    strings.dayView,
                    style: R9Type.micro.copyWith(
                      fontSize: 11,
                      color: ds.primary,
                    ),
                  ),
                if (isToday && !isSelected)
                  Icon(Icons.today_outlined, size: 12, color: ds.primary),
              ],
            ),
            const SizedBox(height: 4),
            if (titles.isEmpty)
              Text(
                strings.noPlan,
                style: R9Type.micro.copyWith(fontSize: 12, color: ds.muted),
              )
            else
              for (final title in titles.take(4))
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(
                    children: [
                      Container(
                        width: 5,
                        height: 5,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: isToday ? ds.primary : ds.faint,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: R9Type.meta.copyWith(
                            fontSize: 12,
                            color: ds.ink2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            if (titles.length > 4)
              Padding(
                padding: const EdgeInsets.only(top: 3, left: 11),
                child: Text(
                  strings.moreCount(titles.length - 4),
                  style: R9Type.micro.copyWith(fontSize: 11, color: ds.muted),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// `mobile.js mobileDay`: one day head, the real timeline, then 24 blank-hour
/// rows that each open the slot editor (E09). The phone never draws the
/// desktop time grid — its hours would be too short to tap.
class _MobileDayView extends StatelessWidget {
  const _MobileDayView({
    required this.day,
    required this.today,
    required this.now,
    required this.digest,
    required this.calendars,
    required this.strings,
    required this.onOpenEvent,
    required this.onOpenTodo,
    required this.onSlot,
    this.hasHiddenCalendars = false,
  });

  final DateTime day;
  final DateTime today;
  final DateTime now;
  final _DayDigest digest;
  final Map<int, Calendar> calendars;
  final R9CalendarStrings strings;
  final bool hasHiddenCalendars;
  final ValueChanged<CalendaEventAdapter> onOpenEvent;
  final void Function(Todo todo, String? occurrence) onOpenTodo;
  final void Function(DateTime start, DateTime end) onSlot;

  /// R13-7 / P2-3: the same default interval as opening the event composer —
  /// next half hour from now to +1h on today, 09:00–10:00 on another day.
  (DateTime, DateTime) _defaultSlot(DateTime now) {
    final today = r9Day(now);
    final start = r9SameDay(day, today)
        ? DateTime(now.year, now.month, now.day).add(
            Duration(minutes: ((now.hour * 60 + now.minute + 29) ~/ 30) * 30),
          )
        : DateTime(day.year, day.month, day.day, 9);
    return (start, start.add(const Duration(hours: 1)));
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final agenda = _AgendaPanel(
      day: day,
      today: today,
      now: now,
      digest: digest,
      calendars: calendars,
      strings: strings,
      hasHiddenCalendars: hasHiddenCalendars,
      onDayView: () {},
      onOpenEvent: onOpenEvent,
      onOpenTodo: onOpenTodo,
      showDayViewLink: false,
      scrollable: false,
    );
    final (slotStart, slotEnd) = _defaultSlot(now);
    return Container(
      color: ds.surface,
      child: ListView(
        key: PageStorageKey('calendar-day-${day.millisecondsSinceEpoch}'),
        padding: const EdgeInsets.only(bottom: 12),
        children: [
          // Visible without scrolling: the primary “新建时段” entry.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: SizedBox(
              height: 44,
              child: FilledButton.icon(
                key: const ValueKey('mobile-new-time-slot'),
                onPressed: () => onSlot(slotStart, slotEnd),
                icon: const Icon(Icons.add, size: 18),
                label: Text(strings.newTimeBlock),
              ),
            ),
          ),
          agenda,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // mobile.js `.m-sec-h`: “空白时段 · 点一小时新建”.
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  child: Row(
                    children: [
                      Text(
                        strings.blankSlots,
                        style: R9Type.meta.copyWith(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: ds.ink,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          strings.blankSlotsHint,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: R9Type.micro.copyWith(color: ds.muted),
                        ),
                      ),
                    ],
                  ),
                ),
                for (var hour = 0; hour < 24; hour++)
                  _BlankHourRow(
                    label:
                        '${r9Two(hour)}:00–${hour + 1 >= 24 ? '24:00' : '${r9Two(hour + 1)}:00'}',
                    onTap: () => onSlot(
                      DateTime(day.year, day.month, day.day, hour),
                      hour + 1 >= 24
                          ? DateTime(day.year, day.month, day.day + 1)
                          : DateTime(day.year, day.month, day.day, hour + 1),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// mobile.js `.m-slot`: a 48px tappable hour with a clearly visible plus.
class _BlankHourRow extends StatelessWidget {
  const _BlankHourRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return InkWell(
      key: ValueKey('blank-hour-$label'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: R9Type.meta.copyWith(
                fontSize: 12.5,
                color: ds.ink2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: ds.primarySoft,
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
              ),
              child: Icon(Icons.add, size: 17, color: ds.primary),
            ),
          ],
        ),
      ),
    );
  }
}

/// `mobile.js` `.m-weak`: a dashed footer row that opens the planning sheet.
class _MobilePlanningBar extends StatelessWidget {
  const _MobilePlanningBar({
    required this.strings,
    required this.count,
    required this.onTap,
    this.pickOne = false,
  });

  final R9CalendarStrings strings;
  final int count;
  final VoidCallback onTap;

  /// mobile.js `mobileDay` names the pick-one intent and links “打开 Planning”;
  /// month/week use the plain “打开待安排 · N 项” form.
  final bool pickOne;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        child: R9DashedBorder(
          radius: ds.r(R9Size.r4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(R9Icons.plan, size: 13, color: ds.muted),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          pickOne
                              ? strings.planningPickOne
                              : strings.planningOpenBar,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: R9Type.meta.copyWith(
                            fontSize: 12,
                            color: ds.muted,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          pickOne
                              ? strings.planningOpenLink
                              : strings.planningOpenCount(count),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: R9Type.meta.copyWith(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ds.ink2,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.arrow_forward, size: 11, color: ds.ink2),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// SPEC §10.3 (1000–1179): the Planning panel as a right-side overlay drawer
/// on top of the time grid. It never takes a column from the grid: the grid
/// keeps its full width, the drawer floats over its right edge with a scrim,
/// and closing it (close button, scrim tap, Escape) returns to the untouched
/// grid. When closed the grid stays in the same tree so its scroll position
/// and drag targets are not rebuilt.
class _NarrowPlanningDrawer extends StatelessWidget {
  const _NarrowPlanningDrawer({
    required this.open,
    required this.onDismiss,
    required this.child,
    required this.panel,
  });

  final bool open;
  final VoidCallback onDismiss;
  final Widget child;
  final Widget panel;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Stack(
      children: [
        Positioned.fill(child: IgnorePointer(ignoring: open, child: child)),
        if (open) ...[
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('calendar-planning-drawer-scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: onDismiss,
              child: ColoredBox(color: ds.scrim),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            child: _DrawerDismissHost(
              onDismiss: onDismiss,
              child: DecoratedBox(
                key: const ValueKey('calendar-planning-drawer'),
                decoration: BoxDecoration(
                  color: ds.surface,
                  border: Border(left: BorderSide(color: ds.line)),
                  boxShadow: R9Shadows.two(context),
                ),
                child: panel,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Gives the overlay drawer keyboard focus so Escape closes it, the desktop
/// counterpart of tapping the scrim. The focus scope is removed with the
/// drawer, so Escape returns to the grid once it is closed.
class _DrawerDismissHost extends StatefulWidget {
  const _DrawerDismissHost({required this.onDismiss, required this.child});

  final VoidCallback onDismiss;
  final Widget child;

  @override
  State<_DrawerDismissHost> createState() => _DrawerDismissHostState();
}

class _DrawerDismissHostState extends State<_DrawerDismissHost> {
  final _focus = FocusNode(debugLabel: 'calendar-planning-drawer');

  @override
  void initState() {
    super.initState();
    // Autofocus the drawer when it mounts so a keyboard user can press
    // Escape immediately; the search field is one Tab away and typing there
    // still closes the drawer with Escape (the scope sits above the field).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  bool _isImeComposing() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final editable =
        ctx is StatefulElement && ctx.state is EditableTextState
        ? ctx.state as EditableTextState
        : ctx.findAncestorStateOfType<EditableTextState>();
    if (editable == null) return false;
    final composing = editable.textEditingValue.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          if (_isImeComposing()) return KeyEventResult.ignored;
          widget.onDismiss();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: widget.child,
    );
  }
}
