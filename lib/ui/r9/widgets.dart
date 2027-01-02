import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database/app_database.dart';
import '../../domain/models/calendar_event_adapter.dart';
import '../../domain/providers/action_projection_provider.dart';
import '../../domain/providers/shortcuts_provider.dart';
import '../../domain/providers/task_allocations_provider.dart';
import '../../domain/providers/todo_pin.dart';
import '../../domain/providers/todos_ui_prefs_provider.dart';
import '../../domain/records/todo_hierarchy.dart';
import '../../l10n/r9_shortcut_strings.dart';
import '../../l10n/r9_strings.dart';
import 'composer_draft.dart';
import 'data.dart';
import 'format.dart';
import 'pages/composer.dart';
import 'primitives.dart';
import 'state.dart';
import 'tokens.dart';

enum R9RowMenuAction { open, arrange, pinTop, pinBottom, unpin, delete }

class R9TodoRow extends ConsumerWidget {
  const R9TodoRow({
    super.key,
    required this.todo,
    required this.today,
    required this.calendars,
    this.occurrenceId,
    this.done,
    this.plannedAt,
    this.missedCount,
    this.completedAt,
    this.occurrenceDue,
    this.occurrenceHasTime,
    this.neutral = false,
    this.compact = false,
    this.showDue,
    this.onToggle,
    this.onOpen,
    this.onArrange,
    this.onPinTop,
    this.onPinBottom,
    this.onUnpin,
    this.onDelete,
    this.reorderIndex,
    this.deleteLabel,
    this.selectionMode = false,
    this.selected = false,
    this.selectable = true,
    this.onSelect,
    this.onLongPress,
    this.ancestorPath,
    this.descendantStats,
    this.onOpenParent,
    this.onOpenSubtasks,
  });

  final Todo todo;
  final DateTime today;
  final Map<int, Calendar> calendars;
  final String? occurrenceId;
  final bool? done;

  /// The plan this row's occurrence is actually placed at, printed as
  /// `已安排 3/4 09:00` — an instance shows ITS plan, never the series' first.
  final DateTime? plannedAt;

  /// How many occurrences this series has missed, printed as `已遗漏 3`.
  final int? missedCount;

  /// When the row was completed, printed as `完成于 3/4` on done rows.
  final DateTime? completedAt;

  /// The instance's own deadline. A series row leaves this null and uses the
  /// series deadline; an instance row must not print the historical anchor.
  final DateTime? occurrenceDue;
  final bool? occurrenceHasTime;

  final bool neutral;
  final bool compact;

  /// Null means "follow the user's list preference" (Settings · 待办).
  final bool? showDue;
  final VoidCallback? onToggle;
  final VoidCallback? onOpen;
  final VoidCallback? onArrange;

  /// R12 P3 pinning: shown in the row's menu when non-null. A pinned row only
  /// offers what changes its state (top, bottom or unpin).
  final VoidCallback? onPinTop;
  final VoidCallback? onPinBottom;
  final VoidCallback? onUnpin;

  /// Custom sort order: the row's index in the reorderable group. Non-null
  /// draws the drag handle that starts a reorder drag.
  final int? reorderIndex;
  final VoidCallback? onDelete;

  /// The destructive action's menu label. An occurrence row skips only that
  /// instance; a series-level row keeps "Move to trash". The default keeps
  /// every existing row unchanged.
  final String? deleteLabel;

  /// R12 #4 multi-selection: when [selectionMode] is true the check becomes a
  /// selection toggle and the row's menus/tap-to-open yield to selection.
  /// A virtual recurring instance row is drawn dimmed and cannot be selected.
  final bool selectionMode;
  final bool selected;
  final bool selectable;
  final VoidCallback? onSelect;
  final VoidCallback? onLongPress;

  /// Root-to-direct-parent chain for a nested todo. Empty/null draws no path.
  /// Tapping the path opens the direct parent via [onOpenParent].
  final List<Todo>? ancestorPath;

  /// Aggregated descendant progress across all depths. Only drawn when
  /// [TodoDescendantStats.hasChildren] is true; tapping opens the subtask
  /// section via [onOpenSubtasks].
  final TodoDescendantStats? descendantStats;
  final VoidCallback? onOpenParent;
  final VoidCallback? onOpenSubtasks;

  bool get _hasRowMenu =>
      !selectionMode &&
      (onArrange != null ||
          onDelete != null ||
          onPinTop != null ||
          onPinBottom != null ||
          onUnpin != null);

  List<PopupMenuEntry<R9RowMenuAction>> _menuItems(BuildContext context) {
    return [
      PopupMenuItem(
        value: R9RowMenuAction.open,
        height: 40,
        child: Text(r9s.openDetail),
      ),
      if (onArrange != null)
        PopupMenuItem(
          value: R9RowMenuAction.arrange,
          height: 40,
          child: Text(r9s.arrangeToTime),
        ),
      if (onPinTop != null)
        PopupMenuItem(
          value: R9RowMenuAction.pinTop,
          height: 40,
          child: Text(r9s.pinToTop),
        ),
      if (onPinBottom != null)
        PopupMenuItem(
          value: R9RowMenuAction.pinBottom,
          height: 40,
          child: Text(r9s.pinToBottom),
        ),
      if (onUnpin != null)
        PopupMenuItem(
          value: R9RowMenuAction.unpin,
          height: 40,
          child: Text(r9s.unpin),
        ),
      if (onDelete != null)
        PopupMenuItem(
          value: R9RowMenuAction.delete,
          height: 40,
          child: Text(deleteLabel ?? r9s.moveToTrash),
        ),
    ];
  }

  void _handleMenuAction(R9RowMenuAction action) {
    switch (action) {
      case R9RowMenuAction.open:
        onOpen?.call();
      case R9RowMenuAction.arrange:
        onArrange?.call();
      case R9RowMenuAction.pinTop:
        onPinTop?.call();
      case R9RowMenuAction.pinBottom:
        onPinBottom?.call();
      case R9RowMenuAction.unpin:
        onUnpin?.call();
      case R9RowMenuAction.delete:
        onDelete?.call();
    }
  }

  /// R9.1 §54: a secondary (right) click opens the same row menu as the
  /// trailing popup, on desktop and on compact phone rows alike.
  Future<void> _showContextMenu(
    BuildContext context,
    Offset globalPosition,
  ) async {
    if (!_hasRowMenu) return;
    final overlay = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlay is! RenderBox || !overlay.hasSize) return;
    final local = overlay.globalToLocal(globalPosition);
    final action = await showMenu<R9RowMenuAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        local.dx,
        local.dy,
        overlay.size.width - local.dx,
        overlay.size.height - local.dy,
      ),
      items: _menuItems(context),
    );
    if (action != null) _handleMenuAction(action);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final isDone = done ?? r9TodoDone(todo);
    final calColor = r9CalendarColor(calendars, todo.calendarId, context);
    final showCalendarName = ref.watch(todoShowCalendarProvider);
    final showDueDate = showDue ?? ref.watch(todoShowDueProvider);
    final isAgent = ref.watch(
      r9AgentTodoIdsProvider.select((ids) => ids.contains(todo.id)),
    );
    // R9.1 §53: only judged rows carry a badge; unjudged rows stay unchanged.
    final autonomy = normalizeAiAutonomyRead(todo.aiAutonomy);
    final hasAutonomy = autonomy != null;
    // §13.5.3: how close a bounded series is to its end. Display only.
    final endInfo = r9TodoRecurring(todo)
        ? ref.watch(
            actionProjectionProvider.select(
              (projection) => projection.valueOrNull?.seriesEndInfo[todo.id],
            ),
          )
        : null;
    final meta = <String>[
      if (showCalendarName == true) r9CalendarName(calendars, todo.calendarId),
      if (r9TodoRecurring(todo))
        r9RepeatLabel(todo.rrule ?? todo.recurrenceRule),
      // mobile.js `mRow` writes the plan as "12/7 15:00 已安排" and the miss as
      // "遗漏 3 次"; the desktop row leads with the verb instead.
      if (plannedAt != null)
        compact
            ? r9s.arrangedOnMobile(r9MdShort(plannedAt!), r9Clock(plannedAt!))
            : r9s.arrangedOn(r9MdShort(plannedAt!), r9Clock(plannedAt!)),
      if (missedCount != null && missedCount! > 0)
        compact
            ? r9s.missedTimesMobile(missedCount!)
            : r9s.missedTimes(missedCount!),
      if (completedAt != null) r9s.completedOn(r9MdShort(completedAt!)),
      if (endInfo != null)
        endInfo.hasEnded
            ? r9s.seriesEnded
            : endInfo.isLast
            ? r9s.seriesLastOne
            : r9s.seriesRemaining(endInfo.remaining),
    ];
    final dueValue = occurrenceDue ?? todo.dueDate;
    final dueHasTime = occurrenceDue != null
        ? (occurrenceHasTime ?? true)
        : r9TodoHasTime(todo);
    final cancelled = r9TodoCancelled(todo);
    final overdue =
        dueValue != null &&
        !isDone &&
        !cancelled &&
        r9DueOverdue(dueValue, today, hasTime: dueHasTime);
    final dueToday =
        dueValue != null && !isDone && !cancelled && r9SameDay(dueValue, today);
    final dueTone = overdue ? ds.danger : (dueToday ? ds.warn : ds.muted);

    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (selectionMode)
          if (selectable && onSelect != null)
            R9Check(
              done: selected,
              onTap: onSelect,
              semanticLabel: selected
                  ? r9s.deselectTodo(todo.summary)
                  : r9s.selectTodo(todo.summary),
            )
          else
            SizedBox(
              width: R9Size.checkHit,
              child: Center(
                child: Icon(Icons.block, size: 13, color: ds.faint),
              ),
            )
        else if (!neutral || onToggle != null)
          R9Check(
            done: isDone,
            onTap: onToggle,
            // A series-level row has no single completion state: its check asks
            // which occurrence to complete instead of claiming one.
            semanticLabel: neutral
                ? r9s.chooseOccurrenceToComplete
                : (isDone
                      ? r9s.uncomplete(todo.summary)
                      : r9s.complete(todo.summary)),
          )
        else
          const SizedBox(width: R9Size.checkHit),
        Expanded(
          child: InkWell(
            onTap: selectionMode ? (selectable ? onSelect : null) : onOpen,
            onLongPress: selectionMode
                ? null
                : (selectable ? onLongPress : null),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // R13-4 P2-5: the title owns the full row width; the
                  // priority flag, Agent pill and meta move to the lines below
                  // so a large text scale or a narrow left column never
                  // squeezes the title into a one-word column.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (r9TodoPinned(todo)) ...[
                        Tooltip(
                          message: r9TodoPinnedTop(todo)
                              ? r9s.pinnedToTop
                              : r9s.pinnedToBottom,
                          child: Icon(
                            Icons.push_pin,
                            size: 13,
                            color: ds.primary,
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          todo.summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (compact
                                      ? R9Type.rowTitleMobile
                                      : R9Type.rowTitle)
                                  .copyWith(
                                    color: isDone ? ds.faint : ds.ink,
                                    decoration: isDone
                                        ? TextDecoration.lineThrough
                                        : null,
                                    decorationColor: ds.faint,
                                  ),
                        ),
                      ),
                    ],
                  ),
                  if (ancestorPath != null && ancestorPath!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    _R9ParentPath(
                      path: ancestorPath!,
                      compact: compact,
                      enabled: !selectionMode && onOpenParent != null,
                      onTap: onOpenParent,
                    ),
                  ],
                  if (meta.isNotEmpty ||
                      isAgent ||
                      hasAutonomy ||
                      todo.priority > 0 ||
                      (descendantStats?.hasChildren ?? false)) ...[
                    const SizedBox(height: 3),
                    // R13-4 P2-5: the flags wrap onto a second line instead of
                    // overflowing a narrow/large-text row; the calendar meta
                    // keeps whatever width is left and ellipsises.
                    LayoutBuilder(
                      builder: (context, box) {
                        final priorityWidth = todo.priority > 0 ? 67.0 : 0.0;
                        const badgeReserve = 70.0;
                        const autonomyReserve = 86.0;
                        const claimReserve = 156.0;
                        final descendantWidth =
                            (descendantStats?.hasChildren ?? false)
                            ? (compact ? 88.0 : 120.0)
                            : 0.0;
                        final metaWidth =
                            (box.maxWidth -
                                    priorityWidth -
                                    (isAgent ? badgeReserve : 0.0) -
                                    (hasAutonomy ? autonomyReserve : 0.0) -
                                    (todo.claimedByAgent != null
                                        ? claimReserve
                                        : 0.0) -
                                    descendantWidth -
                                    16)
                                .clamp(0.0, double.infinity)
                                .toDouble();
                        return Wrap(
                          spacing: 6,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (todo.priority > 0)
                              Tooltip(
                                message: r9PriorityLabel(todo.priority),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      r9PriorityIcon(todo.priority),
                                      size: 15,
                                      color: r9PriorityTone(ds, todo.priority),
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      r9PriorityLabel(todo.priority),
                                      style: R9Type.micro.copyWith(
                                        color: r9PriorityTone(
                                          ds,
                                          todo.priority,
                                        ),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            if (meta.isNotEmpty)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  R9Dot(color: calColor, size: 5),
                                  const SizedBox(width: 4),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: metaWidth,
                                    ),
                                    child: Text(
                                      meta.join(' · '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: R9Type.meta.copyWith(
                                        color: ds.muted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            if (isAgent) const R9AgentBadge(),
                            if (hasAutonomy)
                              R9AutonomyBadge(autonomy: autonomy),
                            if (todo.claimedByAgent != null)
                              R9ClaimBadge(
                                todo: todo,
                                now: ref.watch(r9ClockProvider),
                              ),
                            if (descendantStats != null &&
                                descendantStats!.hasChildren)
                              R9DescendantBadge(
                                stats: descendantStats!,
                                compact: compact,
                                onTap: selectionMode ? null : onOpenSubtasks,
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                  // mobile.js `mRow`: the phone row stacks the deadline under
                  // the meta line instead of squeezing it into the right slot.
                  if (compact && showDueDate == true && dueValue != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      r9DeadlineLabelFor(dueValue, today, hasTime: dueHasTime),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.meta.copyWith(
                        fontSize: 11,
                        color: dueTone,
                        fontWeight: overdue ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        if (showDueDate == true && dueValue != null && !compact)
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Text(
              r9DeadlineLabelFor(dueValue, today, hasTime: dueHasTime),
              style: R9Type.meta.copyWith(
                color: dueTone,
                fontWeight: overdue ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        if (!selectionMode && reorderIndex != null)
          ReorderableDragStartListener(
            index: reorderIndex!,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
              child: Icon(
                Icons.drag_indicator,
                size: 16,
                color: ds.muted,
                semanticLabel: r9s.reorderHandle,
              ),
            ),
          ),
        // mobile.js `mRow`: the square on the right is the arrange action; the
        // deadline itself now lives under the row's meta line.
        if (!selectionMode && compact && onArrange != null)
          R9IconButton(
            icon: R9Icons.plan,
            iconSize: 17,
            tooltip: r9s.arrangeToTime,
            onPressed: onArrange,
          ),
        if (_hasRowMenu && !compact)
          PopupMenuButton<R9RowMenuAction>(
            tooltip: r9s.more,
            padding: EdgeInsets.zero,
            icon: Icon(Icons.more_horiz, size: 14, color: ds.muted),
            iconSize: 14,
            splashRadius: 14,
            onSelected: _handleMenuAction,
            itemBuilder: _menuItems,
          ),
      ],
    );

    return Semantics(
      identifier: 'r9-todo-row-${todo.id}',
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onSecondaryTapUp: (details) =>
            _showContextMenu(context, details.globalPosition),
        child: Container(
          constraints: BoxConstraints(
            minHeight: compact
                ? R9Size.rowMinHeightMobile
                : R9Size.rowMinHeight,
          ),
          margin: EdgeInsets.zero,
          decoration: BoxDecoration(
            color: selectionMode && selected
                ? ds.primary.withValues(alpha: 0.07)
                : Colors.transparent,
            border: Border(bottom: BorderSide(color: ds.lineSoft)),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              hoverColor: ds.free,
              onTap: null,
              onLongPress: selectionMode
                  ? null
                  : (selectable ? onLongPress : null),
              child: Padding(
                padding: EdgeInsets.only(right: compact ? 0 : 4),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The root-to-direct-parent chain under a nested todo's title. Desktop shows
/// the complete path; compact phone rows keep the direct parent and ellipsise
/// any longer ancestry so the row never overflows. Semantics expose the full
/// `A › B › C` path regardless of visual truncation.
class _R9ParentPath extends StatelessWidget {
  const _R9ParentPath({
    required this.path,
    required this.compact,
    required this.enabled,
    required this.onTap,
  });

  final List<Todo> path;
  final bool compact;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final separator = r9s.parentPathSeparator;
    final fullPath = path.map((todo) => todo.summary).join(separator);
    final visible = compact && path.length > 1
        ? '…$separator${path.last.summary}'
        : fullPath;
    final style = R9Type.micro.copyWith(fontSize: 10.5, color: ds.muted);
    final text = Text(
      visible,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final child = Semantics(
      label: fullPath,
      button: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.subdirectory_arrow_right, size: 11, color: ds.muted),
          const SizedBox(width: 2),
          Flexible(child: text),
        ],
      ),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 220 : 520),
      child: enabled
          ? InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: child,
              ),
            )
          : child,
    );
  }
}

class R9EventBlock extends StatelessWidget {
  const R9EventBlock({
    super.key,
    required this.event,
    required this.calendars,
    this.onTap,
  });

  final CalendaEventAdapter event;
  final Map<int, Calendar> calendars;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final color =
        event.color ?? r9CalendarColor(calendars, event.calendarId, context);
    final start = event.start;
    final end = event.end;
    final timeText = event.isAllDay
        ? r9s.allDay
        : '${r9Clock(start)}–${r9Clock(end)}';
    final block = Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: BoxDecoration(
        color: color.withValues(alpha: context.r9Dark ? 0.22 : 0.10),
        borderRadius: const BorderRadius.horizontal(
          right: Radius.circular(R9Size.blockRadius),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // A single coloured edge plus a rounded corner cannot be expressed
          // as a Border, so the accent is a strip of its own. A Stack (rather
          // than IntrinsicHeight + stretch) avoids the 1px text-rounding
          // overflow CanvasKit reports at the bottom of every block.
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            child: Container(width: 3, color: color),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 9, 12, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  event.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.blockTitle.copyWith(color: ds.ink),
                ),
                const SizedBox(height: 3),
                Text(
                  [
                    timeText,
                    r9CalendarName(calendars, event.calendarId),
                    if (event.location != null && event.location!.isNotEmpty)
                      event.location!,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.blockMeta.copyWith(
                    color: ds.ink2.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return InkWell(
      onTap: onTap,
      borderRadius: const BorderRadius.horizontal(
        right: Radius.circular(R9Size.blockRadius),
      ),
      child: block,
    );
  }
}

class R9AllocationBlock extends StatelessWidget {
  const R9AllocationBlock({
    super.key,
    required this.item,
    required this.calendars,
    this.onTap,
    this.onComplete,
  });

  final TaskAllocationCalendarItem item;
  final Map<int, Calendar> calendars;
  final VoidCallback? onTap;

  /// Direct completion, the action the product already had. Null when the
  /// surface is read-only (e.g. a drag preview).
  final VoidCallback? onComplete;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final color = r9CalendarColor(calendars, item.todo.calendarId, context);
    final start = item.allocation.startAt.toLocal();
    final end = item.allocation.endAt.toLocal();
    return InkWell(
      onTap: onTap,
      child: CustomPaint(
        // `.tl-block.alloc`: a dashed outline, not a solid card. The solid
        // left edge is what still marks it as a plan.
        painter: _DashedRoundedRectPainter(color: ds.line),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            color: ds.surface,
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(R9Size.blockRadius),
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Container(width: 3, color: color),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 12, 9),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        _AllocationMarker(
                          color: color,
                          onComplete: onComplete,
                          label: r9s.complete(item.todo.summary),
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            item.todo.summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: R9Type.planTitle.copyWith(color: ds.ink),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${r9Clock(start)}–${r9Clock(end)} · ${r9s.plan} · '
                      '${r9CalendarName(calendars, item.todo.calendarId)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.blockMeta.copyWith(color: ds.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The prototype's 12×12 outlined square. It sits in a 32px touch target and
/// completes the to-do directly instead of opening the detail first.
class _AllocationMarker extends StatelessWidget {
  const _AllocationMarker({
    required this.color,
    required this.onComplete,
    required this.label,
  });

  final Color color;
  final VoidCallback? onComplete;
  final String label;

  @override
  Widget build(BuildContext context) {
    final square = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        border: Border.all(color: color, width: 1.4),
        borderRadius: BorderRadius.circular(2),
      ),
    );
    if (onComplete == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: square,
      );
    }
    return Semantics(
      button: true,
      label: label,
      child: InkResponse(
        onTap: onComplete,
        radius: 16,
        child: SizedBox(width: 24, height: 24, child: Center(child: square)),
      ),
    );
  }
}

class _DashedRoundedRectPainter extends CustomPainter {
  const _DashedRoundedRectPainter({required this.color});

  final Color color;

  static const double radius = R9Size.blockRadius;
  static const double strokeWidth = 1;
  static const double dash = 4;
  static const double gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topRight: const Radius.circular(radius),
      bottomRight: const Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedRoundedRectPainter oldDelegate) =>
      oldDelegate.color != color;
}

class R9DueRow extends StatelessWidget {
  const R9DueRow({
    super.key,
    required this.todo,
    required this.today,
    this.onTap,
    this.at,
  });

  final Todo todo;
  final DateTime today;
  final VoidCallback? onTap;

  /// The exact instant of a recurring instance. Null means the series' own
  /// deadline; an instance must never borrow the series' historical anchor.
  final DateTime? at;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final due = at ?? todo.dueDate!;
    final overdue = at != null
        ? due.isBefore(DateTime.now())
        : r9TodoOverdue(todo, today) && !r9SameDay(due, today);
    final tone = overdue ? ds.danger : ds.warn;
    final label = overdue ? r9s.overdueNoTimeline : r9s.dueNoTimeline;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            SizedBox(
              width: R9Size.timeGutter,
              child: Text(
                r9TodoHasTime(todo) ? r9Clock(due) : '',
                style: R9Type.gutter.copyWith(color: ds.muted),
              ),
            ),
            SizedBox(
              width: 16,
              child: Center(
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: tone,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                todo.summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: R9Type.meta.copyWith(
                  color: ds.ink,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 7),
            // The prototype's deadline is a small inline capsule, not a
            // right-aligned trailing label: the text reads as one line while
            // the pill says the row is a constraint, not a time block.
            Container(
              padding: const EdgeInsets.fromLTRB(5, 2, 6, 2),
              decoration: BoxDecoration(
                border: Border.all(color: ds.line),
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
              ),
              child: Text(
                label,
                maxLines: 1,
                style: R9Type.micro.copyWith(color: ds.muted, fontSize: 10),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class R9NowLine extends StatelessWidget {
  const R9NowLine({super.key, required this.now});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          SizedBox(
            width: R9Size.timeGutter,
            child: Text(
              // today.js `.now-row .t` prints “现在 05:20”, not the bare clock:
              // the gutter label has to say what the accent rule means. The
              // phone timeline's gutter is narrower (mobile.js `.m-tl-row .tm`
              // is 52px), so it keeps the bare clock and lets the line speak.
              context.r9Desktop ? r9s.nowAt(r9Clock(now)) : r9Clock(now),
              maxLines: 1,
              softWrap: false,
              style: R9Type.gutter.copyWith(
                color: ds.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 16),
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

class R9NowCard extends StatelessWidget {
  const R9NowCard({
    super.key,
    required this.kicker,
    required this.title,
    required this.meta,
    this.onTap,
    this.icon,
  });

  final String kicker;
  final String title;
  final String meta;
  final VoidCallback? onTap;

  /// mobile.js `.m-nowcard .k` leads with a clock glyph; desktop's `.now-card`
  /// kicker is text only.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    // base.css `.now-card` paints its bar and kicker with the global accent
    // (`--accent`); the calendar variables the prototype passes go unused.
    final accent = ds.primary;
    const radius = BorderRadius.horizontal(
      right: Radius.circular(R9Size.blockRadius),
    );
    return InkWell(
      onTap: onTap,
      borderRadius: radius,
      child: Container(
        margin: const EdgeInsets.only(bottom: 14),
        decoration: BoxDecoration(
          color: ds.surface,
          border: Border.all(color: ds.line),
          borderRadius: radius,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            // The accent bar is its own strip: a border with one coloured
            // side cannot be combined with a rounded rectangle.
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(width: 3, color: accent),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 13, 15, 13),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (icon != null) ...[
                        Icon(icon, size: 11, color: accent),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          kicker,
                          style: R9Type.micro.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.2,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: R9Type.sectionTitle.copyWith(
                      fontSize: 15,
                      color: ds.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(meta, style: R9Type.meta.copyWith(color: ds.muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class R9ComposerBar extends ConsumerWidget {
  const R9ComposerBar({super.key, required this.onTap, this.origin = 'today'});

  final VoidCallback onTap;
  final String origin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final draft = ref.watch(r9ComposerProvider) != null;
    final newTodoLabel = shortcutBindingLabel(
      ref.watch(shortcutBindingsProvider)[ShortcutAction.newTodo]!,
    );
    final shortcutStrings = R9ShortcutStrings(Localizations.localeOf(context));
    return Padding(
      padding: EdgeInsets.fromLTRB(
        context.r9Desktop ? 26 : 16,
        0,
        context.r9Desktop ? 26 : 16,
        16,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: R9Size.composerWidth),
        child: Material(
          color: ds.surface,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
            child: Container(
              height: R9Size.composerBarHeight,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
                border: Border.all(color: ds.line),
                boxShadow: R9Shadows.one(context),
              ),
              child: Row(
                children: [
                  Icon(Icons.add, size: 14, color: ds.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            draft
                                ? r9s.continueDraft
                                : origin == 'calendar'
                                ? r9s.addEventOrTodo
                                : r9s.addTodoOrEvent,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: R9Type.body.copyWith(color: ds.faint),
                          ),
                        ),
                        // calendar.js `.cbar` prints the default kind beside
                        // the placeholder; it is context, not a second field.
                        if (!draft && origin == 'calendar') ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              r9s.defaultCreatesEvent,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: R9Type.micro.copyWith(color: ds.faint),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (draft)
                    Tooltip(
                      message: r9s.draftExists,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: ds.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    )
                  else if (context.r9Desktop)
                    Tooltip(
                      message: shortcutStrings.newShortcutTip(newTodoLabel),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          border: Border.all(color: ds.line),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          newTodoLabel,
                          style: R9Type.micro.copyWith(
                            fontSize: 9.5,
                            color: ds.faint,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The workspace's composer slot: the live draft card when the composer is
/// expanded, otherwise the quiet "record something" bar. Both live in the same
/// place so opening the composer does not move the page under the user.
class R9ComposerSlot extends ConsumerWidget {
  const R9ComposerSlot({
    super.key,
    required this.origin,
    required this.fallbackDate,
  });

  final R9ComposerOrigin origin;
  final DateTime fallbackDate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(r9ComposerProvider);
    final open = ref.watch(r9ComposerOpenProvider);
    // On a phone the shell already floats the draft as a sheet. This slot
    // keeps the quiet bar underneath; rendering the inline card here too
    // produced a second composer behind the sheet.
    final mobile = MediaQuery.sizeOf(context).width < R9Size.desktopBreakpoint;
    if (!mobile && draft != null && open && !draft.capture) {
      return const R9ComposerSurface(mobile: false);
    }
    return R9ComposerBar(
      origin: origin == R9ComposerOrigin.calendar ? 'calendar' : 'today',
      onTap: () => openR9Composer(
        ref,
        R9ComposerSeed(
          kind: origin == R9ComposerOrigin.calendar
              ? R9ComposerKind.event
              : R9ComposerKind.todo,
          origin: origin,
          date: fallbackDate,
        ),
      ),
    );
  }
}

/// A series whose rule cannot be parsed would otherwise vanish from the
/// projections without a trace — its deadlines silently disappeared. One
/// shared banner names the failure on every surface that projects instances,
/// and its action opens the affected to-do so the rule can be repaired.
class R9RecurrenceErrorBanner extends ConsumerWidget {
  const R9RecurrenceErrorBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final hidden = ref.watch(r9HiddenCalendarsProvider);
    final errors =
        ref
            .watch(actionProjectionProvider)
            .valueOrNull
            ?.recurrenceExpansionErrors ??
        const <RecurringExpansionError>[];
    final visible = errors
        .where((error) => !hidden.contains(error.todo.calendarId))
        .toList();
    if (visible.isEmpty) return const SizedBox.shrink();
    final todo = visible.first.todo;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(11, 8, 4, 8),
        decoration: BoxDecoration(
          color: ds.warnSoft,
          border: Border.all(color: ds.warn.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, size: 15, color: ds.warn),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                r9s.recurrenceLoadError,
                style: R9Type.meta.copyWith(color: ds.ink2, height: 1.45),
              ),
            ),
            const SizedBox(width: 4),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () =>
                  ref.read(r9WorkspaceProvider.notifier).openTodo(todo.id),
              child: Text(
                r9s.openDetail,
                style: R9Type.meta.copyWith(
                  color: ds.ink2,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A vertical list of to-do rows that can be dragged into a custom order.
///
/// It is shrink-wrapped and never scrolls itself: the surrounding page list
/// owns the scroll, and only the drag handle on each row starts a drag.
class R9ReorderableRows extends StatelessWidget {
  const R9ReorderableRows({
    super.key,
    required this.ids,
    required this.rowBuilder,
    required this.onReorder,
  });

  /// The row ids in their displayed order; one key per row.
  final List<int> ids;
  final Widget Function(BuildContext context, int index) rowBuilder;
  final void Function(int oldIndex, int newIndex) onReorder;

  @override
  Widget build(BuildContext context) {
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      primary: false,
      buildDefaultDragHandles: false,
      itemCount: ids.length,
      onReorderItem: onReorder,
      itemBuilder: (context, index) => KeyedSubtree(
        key: ValueKey('r9-reorder-row-${ids[index]}'),
        child: rowBuilder(context, index),
      ),
    );
  }
}
