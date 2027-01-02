import 'dart:async';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/models/calendar_event_adapter.dart';
import '../../../domain/providers/action_projection_provider.dart';
import '../../../domain/providers/ai_provider.dart';
import '../../../domain/providers/ai_scheduler_provider.dart';
import '../../../domain/providers/attachments_provider.dart';
import '../../../domain/providers/database_provider.dart';
import '../../../domain/providers/events_provider.dart';
import '../../../domain/providers/feature_flags_provider.dart';
import '../../../domain/providers/reminders_provider.dart';
import '../../../domain/providers/spaces_provider.dart';
import '../../../domain/providers/tags_provider.dart';
import '../../../domain/providers/task_allocations_provider.dart';
import '../../../domain/providers/todo_pin.dart';
import '../../../domain/providers/todo_pin_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/records/record_scope.dart';
import '../../../domain/records/todo_occurrence.dart';
import '../../../domain/records/writers/todo_writer.dart';
import '../../../domain/utils/effort.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../data.dart';
import '../feedback.dart';
import '../format.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import 'editors.dart';
import 'pickers/date_pickers.dart';
import 'sheets.dart';

class R9DetailPane extends ConsumerWidget {
  const R9DetailPane({super.key, required this.mobile});

  final bool mobile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(r9WorkspaceProvider);
    final ds = context.r9;
    final l = R9EditorStrings.of(context);

    final child = workspace.todoDetailId != null
        ? _TodoDetail(
            id: workspace.todoDetailId!,
            occurrenceId: workspace.todoOccurrence,
            mobile: mobile,
          )
        : workspace.eventDetailId != null
        ? _EventDetail(
            id: workspace.eventDetailId!,
            occurrenceStart: workspace.eventOccurrenceStart,
            mobile: mobile,
          )
        : Center(
            child: Text(
              l.nothingSelected,
              style: R9Type.body.copyWith(color: ds.muted),
            ),
          );

    if (mobile) {
      return ColoredBox(color: ds.bg, child: child);
    }
    final windowWidth = MediaQuery.sizeOf(context).width;
    return _ResizableDetailPane(
      windowWidth: windowWidth,
      width: R9Size.clampDetailPaneWidth(
        workspace.detailPaneWidth,
        windowWidth,
      ),
      onCommit: (value) =>
          ref.read(r9WorkspaceProvider.notifier).setDetailPaneWidth(value),
      onReset: () =>
          ref.read(r9WorkspaceProvider.notifier).resetDetailPaneWidth(),
      child: child,
    );
  }
}

/// Master-detail right pane (>=1180px desktop) with a left-edge drag handle.
/// Dragging left widens the pane; the live preview follows the pointer, then
/// the final width is clamped to the window and persisted by the workspace.
class _ResizableDetailPane extends StatefulWidget {
  const _ResizableDetailPane({
    required this.windowWidth,
    required this.width,
    required this.onCommit,
    required this.onReset,
    required this.child,
  });

  final double windowWidth;
  final double width;
  final ValueChanged<double> onCommit;
  final VoidCallback onReset;
  final Widget child;

  @override
  State<_ResizableDetailPane> createState() => _ResizableDetailPaneState();
}

class _ResizableDetailPaneState extends State<_ResizableDetailPane> {
  static const double _handleWidth = 8;

  double? _dragWidth;
  bool _hover = false;

  void _onStart(DragStartDetails _) {
    setState(() => _dragWidth = widget.width);
  }

  void _onUpdate(DragUpdateDetails details) {
    final current = _dragWidth ?? widget.width;
    // Dragging the left edge leftwards (negative dx) widens the pane.
    setState(() => _dragWidth = current - details.delta.dx);
  }

  void _onEnd(DragEndDetails _) {
    final raw = _dragWidth;
    if (raw == null) return;
    final clamped = R9Size.clampDetailPaneWidth(raw, widget.windowWidth);
    setState(() => _dragWidth = null);
    widget.onCommit(clamped);
  }

  void _onCancel() => setState(() => _dragWidth = null);

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final dragged = _dragWidth;
    final width = dragged == null
        ? widget.width
        : R9Size.clampDetailPaneWidth(dragged, widget.windowWidth);
    final highlighted = _hover || dragged != null;
    return SizedBox(
      width: width,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            decoration: BoxDecoration(
              color: ds.bg,
              border: Border(left: BorderSide(color: ds.line)),
            ),
            child: widget.child,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: _handleWidth,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeLeftRight,
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: Semantics(
                identifier: 'r9-detail-pane-resize-handle',
                label: l.resizeDetailPane,
                hint: l.resizeDetailPaneHint,
                child: GestureDetector(
                  key: const ValueKey('r9-detail-pane-resize-handle'),
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onHorizontalDragStart: _onStart,
                  onHorizontalDragUpdate: _onUpdate,
                  onHorizontalDragEnd: _onEnd,
                  onHorizontalDragCancel: _onCancel,
                  onDoubleTap: widget.onReset,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: highlighted ? 2 : 1,
                      color: highlighted ? ds.primary : Colors.transparent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// `base.css .dp-head` — or, on the phone, the detail page's own
/// `.m-sub-top` band: a 44px back arrow, the kind centred, and a 40px spacer
/// (mobile.js `mobileSubPage` builds that band outside `detail.js`).
class _DetailHeader extends StatelessWidget {
  const _DetailHeader({
    required this.label,
    required this.mobile,
    required this.onClose,
    required this.onEdit,
    required this.editTooltip,
    this.showEdit = true,
    this.kindLabel,
    this.badge,
  });

  final String label;
  final bool mobile;
  final VoidCallback onClose;
  final VoidCallback onEdit;
  final String editTooltip;
  final bool showEdit;

  /// The `.dp-head` kind when it differs from the band title (a recurring
  /// occurrence is titled "待办 · 本次" but its head still just says 待办).
  final String? kindLabel;

  /// `detail.js scopeBadge`: a `.badge.series` pill beside the kind —
  /// `系列` on a series entry, `本次 · 12/6` on one occurrence.
  final String? badge;

  Widget _kind(BuildContext context) {
    final ds = context.r9;
    return Text(
      kindLabel ?? label,
      style: R9Type.groupLabel.copyWith(
        fontSize: 10.5,
        letterSpacing: 0.7,
        color: ds.muted,
      ),
    );
  }

  /// `base.css .badge.series`: 17px tall, 10px 600, transparent fill with a
  /// hairline border and faint text — quieter than the chip row below.
  Widget _badge(BuildContext context) {
    final ds = context.r9;
    return Container(
      height: 17,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        border: Border.all(color: ds.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(R9Icons.repeat, size: 10, color: ds.faint),
          const SizedBox(width: 3),
          Text(
            badge!,
            style: R9Type.micro.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: ds.faint,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    if (mobile) {
      // mobile.js `mobileSubPage` draws its own `.m-sub-top` band above the
      // detail, and `detail.js`'s `.dp-head` (kind row) stays under it.
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ds.line)),
            ),
            child: Row(
              children: [
                R9IconButton(
                  icon: Icons.arrow_back,
                  iconSize: 19,
                  tooltip: r9s.back,
                  onPressed: onClose,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: R9Type.rowTitle.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ds.ink,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 40),
              ],
            ),
          ),
          Container(
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ds.lineSoft)),
            ),
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                _kind(context),
                if (badge != null) ...[
                  // `.dp-head{gap:8px}` plus `.badge.series{margin-left:2px}`.
                  const SizedBox(width: 10),
                  _badge(context),
                ],
              ],
            ),
          ),
        ],
      );
    }
    return Container(
      // base.css `.dp-head`: `min-height:52px; padding:12px 16px` — the kind
      // sits at the leading edge and the 30px close button at the far right.
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.lineSoft)),
      ),
      child: Row(
        children: [
          _kind(context),
          if (badge != null) ...[
            // `.dp-head{gap:8px}` plus `.badge.series{margin-left:2px}`.
            const SizedBox(width: 10),
            _badge(context),
          ],
          const Spacer(),
          if (showEdit)
            R9IconButton(
              icon: Icons.edit_outlined,
              iconSize: 16,
              tooltip: editTooltip,
              onPressed: onEdit,
            ),
          R9IconButton(
            icon: Icons.close,
            iconSize: 15,
            tooltip: r9s.close,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _MissingDetail extends StatelessWidget {
  const _MissingDetail({
    required this.label,
    required this.mobile,
    required this.onClose,
    required this.message,
  });

  final String label;
  final bool mobile;
  final VoidCallback onClose;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _DetailHeader(
          label: label,
          mobile: mobile,
          onClose: onClose,
          onEdit: () {},
          editTooltip: '',
          showEdit: false,
        ),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: R9Type.body.copyWith(color: context.r9.muted),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Todo detail ───────────────────────────────────────────────────────────

class _TodoDetail extends ConsumerWidget {
  const _TodoDetail({
    required this.id,
    required this.occurrenceId,
    required this.mobile,
  });

  final int id;
  final String? occurrenceId;
  final bool mobile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = R9EditorStrings.of(context);
    final async = ref.watch(liveTodoProvider(id));
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => _MissingDetail(
        label: l.todo,
        mobile: mobile,
        onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
        message: l.todoLoadFailed,
      ),
      data: (todo) {
        if (todo == null) {
          return _MissingDetail(
            label: l.todo,
            mobile: mobile,
            onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
            message: l.todoGone,
          );
        }
        return _TodoDetailBody(
          todo: todo,
          occurrenceId: occurrenceId,
          mobile: mobile,
        );
      },
    );
  }
}

class _TodoDetailBody extends ConsumerStatefulWidget {
  const _TodoDetailBody({
    required this.todo,
    required this.occurrenceId,
    required this.mobile,
  });

  final Todo todo;
  final String? occurrenceId;
  final bool mobile;

  @override
  ConsumerState<_TodoDetailBody> createState() => _TodoDetailBodyState();
}

class _TodoDetailBodyState extends ConsumerState<_TodoDetailBody> {
  bool _busy = false;
  final Set<int> _cancellingPlanIds = <int>{};

  Todo get todo => widget.todo;
  String? get occurrenceId => widget.occurrenceId;
  bool get mobile => widget.mobile;

  Future<void> _forceReleaseClaim(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final db = ref.read(databaseProvider);
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          await TodoWriter.forceReleaseClaim(db, todo.id);
          if (context.mounted) _showSnack(context, r9s.claimForceReleased);
        } catch (error) {
          debugPrint('r9 detail: force release claim failed: $error');
          if (context.mounted) {
            _showSnackOn(messenger, r9s.claimForceReleaseFailed);
          }
        }
      });

  Future<void> _runGuarded(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = R9EditorStrings.of(context);
    final ds = context.r9;
    final now = ref.watch(r9ClockProvider);
    final today = r9Day(now);
    final calendars = ref.watch(r9CalendarsProvider);
    final states =
        ref.watch(actionTaskInstanceStatesProvider).valueOrNull ??
        const <TaskInstanceState>[];
    final reminders =
        ref.watch(todoRemindersProvider(todo.id)).valueOrNull ??
        const <Reminder>[];
    final attachments =
        ref.watch(todoAttachmentsProvider(todo.id)).valueOrNull ??
        const <Attachment>[];
    final tags =
        ref.watch(todoTagsProvider(todo.id)).valueOrNull ?? const <Tag>[];
    final spaces =
        ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    final todoSpace = todo.spaceId ?? personalSpaceSlug;
    final spaceName = todoSpace == personalSpaceSlug
        ? l.spacePersonal
        : todoSpace == sharedSpaceSlug
        ? l.spaceShared
        : spaces
                  .where((space) => space.slug == todoSpace)
                  .map((space) => space.name)
                  .firstOrNull ??
              todoSpace;
    final isAgentTodo = tags.any((tag) => isAgentTagName(tag.name));
    // R9.1 §53: the judgement badge and its one-line reason are read-only
    // here; the editor is where a person sets or clears them.
    final autonomy = normalizeAiAutonomyRead(todo.aiAutonomy);
    final autonomyReason = autonomy == null
        ? null
        : normalizeAiAutonomyReasonRead(todo.aiAutonomyReason);
    final allPlans =
        ref.watch(taskAllocationsForTodoProvider(todo.id)).valueOrNull ??
        const <TaskAllocation>[];
    final subtasks =
        ref.watch(subtasksProvider(todo.id)).valueOrNull ?? const <Todo>[];
    final plans = allPlans
        .where(
          (row) =>
              row.state == 'active' &&
              (occurrenceId == null || row.occurrenceId == occurrenceId),
        )
        .toList();

    final occurrence = occurrenceId == null
        ? null
        : resolveTodoOccurrence(todo, occurrenceId!);
    final occurrenceState = _stateForOccurrence(states, todo, occurrenceId);
    final skipped = r9InstanceSkipped(occurrenceState);
    final done = occurrenceId != null
        ? r9InstanceCompleted(occurrenceState)
        : r9TodoDone(todo);
    final cancelled = r9TodoCancelled(todo);
    // The occurrence owns its deadline and value type. Falling back to the
    // series' `dueDate`/`dueHasTime` rebuilt a wall clock in the device zone
    // and made DATE instances look timed.
    final due = occurrence != null ? r9OccurrenceDue(occurrence) : todo.dueDate;
    final hasTime = occurrence != null
        ? r9OccurrenceHasTime(occurrence)
        : r9TodoHasTime(todo);
    final overdue = _isOverdue(due, hasTime, today, done || skipped, cancelled);
    final recurring = r9TodoRecurring(todo);
    final shownRule = todo.recurrenceRule ?? todo.rrule;
    // §13.5.3: the end hint is read from the projection (display only); the
    // extension action writes the rule through the scoped writer.
    final endInfo = recurring
        ? ref
              .watch(actionProjectionProvider)
              .valueOrNull
              ?.seriesEndInfo[todo.id]
        : null;
    // detail.js `scopeThis`: an occurrence is opened from one instance, so the
    // series-owned fields (title, due, priority, tags, attachments, repeat,
    // calendar, notes) are read-only and the plan list shows only this date.
    final scopeThis = occurrenceId != null;
    final occurrenceDay = scopeThis ? l.occurrenceDay(occurrenceId!) : null;
    final occurrenceDate = scopeThis
        ? _occurrenceDateFromId(occurrenceId!)
        : null;
    // detail.js `.dp-sub`: a series entry says 整个系列, an occurrence names its
    // date, a plain to-do prints its deadline; a subtask appends
    // `· 属于「parent」`.
    final subLine = scopeThis
        ? l.detailSubOccurrence(occurrenceDay!)
        : (recurring ? l.detailSubSeries : l.detailSubDay(due));
    final parentId = todo.parentId;
    final parentTitle = parentId == null
        ? null
        : ref.watch(liveTodoProvider(parentId)).valueOrNull?.summary;

    return Column(
      children: [
        _DetailHeader(
          // mobile.js `mobileSubPage`: `待办 · 本次` / `待办 · 系列` on a
          // series, plain `待办` otherwise.
          label: !recurring
              ? l.todo
              : scopeThis
              ? '${l.todo} · ${l.thisOccurrence}'
              : '${l.todo} · ${l.series}',
          kindLabel: l.todo,
          // detail.js scopeBadge: `系列` on a series entry, `本次 · 12/6` on
          // one occurrence; a plain to-do has no badge.
          badge: !recurring
              ? null
              : (scopeThis && occurrenceDate != null
                    ? l.occurrenceBadgeShort(l.monthDayShort(occurrenceDate))
                    : l.seriesShort),
          mobile: mobile,
          onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
          onEdit: () {},
          editTooltip: '',
          showEdit: false,
        ),
        Expanded(
          child: ListView(
            // base.css `.dp-body {padding:4px 20px 20px}`; the phone's
            // `.m-scroll>.dp-body` starts at 0 and keeps the 16px gutters.
            padding: EdgeInsets.fromLTRB(
              mobile ? 16 : 20,
              mobile ? 0 : 4,
              mobile ? 16 : 20,
              20,
            ),
            children: [
              // detail.js `.dp-title`: the title is read-only on an occurrence
              // and carries the `.lockhint` pill `标题属于整个系列`.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: InkWell(
                        onTap: scopeThis
                            ? () => _showSnack(
                                context,
                                l.seriesFieldLockedFor(l.titleLabel),
                              )
                            : () => _rename(context, ref, todo.summary),
                        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                        child: Text(
                          todo.summary,
                          style:
                              (mobile
                                      ? R9Type.detailTitleMobile
                                      : R9Type.detailTitle)
                                  .copyWith(
                                    color: done || cancelled
                                        ? ds.faint
                                        : ds.ink,
                                    decoration: done
                                        ? TextDecoration.lineThrough
                                        : null,
                                    decorationColor: ds.faint,
                                  ),
                        ),
                      ),
                    ),
                  ),
                  if (isAgentTodo)
                    const Padding(
                      padding: EdgeInsets.only(top: 17, left: 8),
                      child: R9AgentBadge(),
                    ),
                  if (scopeThis)
                    Padding(
                      padding: const EdgeInsets.only(top: 18, left: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: ds.line),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.lock_outline, size: 9, color: ds.faint),
                            const SizedBox(width: 3),
                            Text(
                              l.seriesTitleLocked,
                              style: R9Type.micro.copyWith(
                                fontSize: 10,
                                color: ds.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              // detail.js `dp-sub{padding:6px 0 0 32px}`: the date indents
              // under the title's text, not under its left edge. On the phone
              // `.dp-sub.padl0` drops the indent (the title has no glyph).
              Padding(
                padding: EdgeInsets.only(top: 6, left: mobile ? 0 : 32),
                child: Text(
                  parentTitle == null
                      ? subLine
                      : '$subLine · ${l.detailSubChild(parentTitle)}',
                  style: R9Type.meta.copyWith(fontSize: 11.5, color: ds.muted),
                ),
              ),
              if (autonomy != null) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: EdgeInsets.only(left: mobile ? 0 : 32),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      R9AutonomyBadge(autonomy: autonomy),
                      if (autonomyReason != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          l.autonomyReasonLine(autonomyReason),
                          style: R9Type.meta.copyWith(
                            fontSize: 11.5,
                            color: ds.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (todo.claimedByAgent != null) ...[
                const SizedBox(height: 8),
                Padding(
                  padding: EdgeInsets.only(left: mobile ? 0 : 32),
                  child: _ClaimLeaseBlock(
                    todo: todo,
                    now: now,
                    busy: _busy,
                    onForceRelease: () => _forceReleaseClaim(context, ref),
                  ),
                ),
              ],
              if (done || cancelled || skipped) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (done)
                      R9Chip(label: l.completedBadge, tone: R9ChipTone.warn),
                    if (skipped) R9Chip(label: l.skippedBadge),
                    if (cancelled) R9Chip(label: l.cancelledBadge),
                  ],
                ),
              ],
              // Subtasks sit directly under the title and status badges instead
              // of below 时间 / 整理 / 计划 / 内容, so breaking a task down and
              // checking its progress never requires a long scroll (§27.8).
              R9SectionHead(
                label: l.subtasks,
                topPadding: 4,
                // detail.js `.section-h .ct`: `0/1` beside the head, not a
                // separate progress line above the rows.
                count: subtasks.isEmpty
                    ? null
                    : l.subtaskHeadCount(
                        subtasks.where(r9TodoDone).length,
                        subtasks.length,
                      ),
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if ((ref
                                .watch(featureFlagsProvider)
                                .valueOrNull
                                ?.isEnabled(FeatureFlag.aiAssistant) ??
                            false) &&
                        ref.watch(aiConfigProvider).valueOrNull != null) ...[
                      R9TextAction(
                        label: l.aiBreakdown,
                        onPressed: () => _aiBreakdown(context, ref),
                      ),
                      const SizedBox(width: 10),
                    ],
                    R9TextAction(
                      label: l.addSubtask,
                      onPressed: () => _addSubtask(context, ref, todo),
                    ),
                    if (!recurring &&
                        !scopeThis &&
                        subtasks.any(
                          (subtask) =>
                              !r9TodoDone(subtask) && !r9TodoCancelled(subtask),
                        )) ...[
                      const SizedBox(width: 10),
                      R9TextAction(
                        label: l.carryOverSubtasks,
                        onPressed: () =>
                            _carryOverSubtasks(context, ref, todo, today),
                      ),
                    ],
                  ],
                ),
              ),
              _SubtasksSection(parent: todo, l: l, calendars: calendars),
              R9SectionHead(label: l.timeSection),
              // detail.js `.scopeline`: the repeat rule lives in the 时间
              // section as a `重复待办` badge + its rule, not as a chip row
              // under the title.
              if (recurring)
                _ScopeLine(
                  badge: l.repeatTodoBadge,
                  text: l.repeatSummary(shownRule),
                ),
              _DetailField(
                label: l.due,
                value: due == null ? l.noDue : l.detailDeadline(due, hasTime),
                icon: R9Icons.deadline,
                locked: scopeThis,
                // detail.js `dueLine`: a real due date is warm (`.tx-warn`);
                // only an overdue one turns red (`.tx-err`).
                valueColor: due == null
                    ? null
                    : (overdue ? ds.danger : ds.warn),
                mutedValue: due == null,
                // `本次派生` marks a deadline inherited from the series; the
                // `已逾期` tag follows it on a late occurrence.
                valueTag: scopeThis && due != null
                    ? (overdue
                          ? '${l.derivedDueTag} · ${l.overdueSuffix}'
                          : l.derivedDueTag)
                    : null,
                valueTagColor: overdue ? ds.danger : ds.muted,
                onTap: scopeThis
                    ? () => _showSnack(context, l.seriesFieldLockedFor(l.due))
                    : () => _changeDue(context, ref, due, hasTime),
              ),
              _DetailField(
                label: l.planExecution,
                // detail.js: `1 段` on a series; on an occurrence it counts
                // both scopes — `本次 1 段 · 系列共 3 段`.
                value: scopeThis
                    ? (plans.isEmpty
                          ? l.planOccurrenceEmpty(allPlans.length)
                          : l.planOccurrenceField(
                              plans.length,
                              allPlans.length,
                            ))
                    : (plans.isEmpty
                          ? l.unscheduled
                          : l.planSegments(plans.length)),
                icon: R9Icons.plan,
                mutedValue: plans.isEmpty,
                onTap: () => _arrange(context, ref, due: due),
              ),
              _DetailField(
                label: l.repeat,
                value: recurring ? l.repeatSummary(shownRule) : l.repeatNever,
                icon: R9Icons.repeat,
                mutedValue: !recurring,
                locked: scopeThis,
                onTap: scopeThis
                    ? () =>
                          _showSnack(context, l.seriesFieldLockedFor(l.repeat))
                    : () => _edit(context, ref),
              ),
              _DetailField(
                label: l.reminders,
                value: reminders.isEmpty
                    ? l.noReminders
                    : _reminderLine(l, reminders, today),
                icon: R9Icons.reminder,
                mutedValue: reminders.isEmpty,
                locked: scopeThis,
                onTap: scopeThis
                    ? () => _showSnack(
                        context,
                        l.seriesFieldLockedFor(l.reminders),
                      )
                    : () => _edit(context, ref),
              ),
              R9SectionHead(label: l.organizer),
              _DetailField(
                label: l.calendar,
                value: _calendarName(calendars, todo.calendarId, l),
                icon: Icons.folder_outlined,
                locked: scopeThis,
                onTap: scopeThis
                    ? () => _showSnack(
                        context,
                        l.seriesFieldLockedFor(l.calendar),
                      )
                    : () => _pickCalendar(context, ref),
              ),
              // SPEC §11.3: all four priority levels are direct controls, never
              // a chevron that opens a sheet which only looks clickable.
              // detail.js draws this as a `.field` row — `I('alert', 12)
              // 优先级` at the left, `.fv.prio-inline` (26px segments, 10px
              // padding) right-aligned — with the field's bottom hairline.
              // On an occurrence the segments are disabled (`scopeThis`).
              InkWell(
                onTap: scopeThis
                    ? () => _showSnack(
                        context,
                        l.seriesFieldLockedFor(l.priority),
                      )
                    : null,
                child: Container(
                  constraints: BoxConstraints(
                    minHeight:
                        MediaQuery.sizeOf(context).width <
                            R9Size.desktopBreakpoint
                        ? 52
                        : 48,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: ds.lineSoft)),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final label = Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // The priority field leads with the shared flag, the
                          // same glyph a row and the composer use.
                          Icon(R9Icons.priority, size: 12, color: ds.faint),
                          const SizedBox(width: 6),
                          Text(
                            l.priority,
                            style: R9Type.fieldLabel.copyWith(color: ds.muted),
                          ),
                          if (scopeThis) ...[
                            const SizedBox(width: 4),
                            Icon(Icons.lock_outline, size: 12, color: ds.faint),
                          ],
                        ],
                      );
                      final segmented = AbsorbPointer(
                        absorbing: scopeThis,
                        child: R9Segmented<int>(
                          value: todo.priority,
                          inline: true,
                          disabled: scopeThis,
                          onChanged: (value) =>
                              _setPriority(context, ref, value),
                          options: [
                            R9SegmentedOption(0, l.priorityNone),
                            R9SegmentedOption(
                              1,
                              l.priorityLow,
                              tone: (c) => r9PriorityTone(c, 1),
                            ),
                            R9SegmentedOption(
                              2,
                              l.priorityMedium,
                              tone: (c) => r9PriorityTone(c, 2),
                            ),
                            R9SegmentedOption(
                              3,
                              l.priorityHigh,
                              tone: (c) => r9PriorityTone(c, 3),
                            ),
                          ],
                        ),
                      );
                      // A narrow phone pane cannot fit the label and four
                      // segments on one line; it stacks them, left-aligned.
                      if (mobile && constraints.maxWidth < 330) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label,
                              const SizedBox(height: 6),
                              segmented,
                            ],
                          ),
                        );
                      }
                      return Row(
                        children: [
                          label,
                          const SizedBox(width: 14),
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerRight,
                              // A 400px pane with wide labels (English, or the
                              // square-glyph test font) can outgrow the row;
                              // scaling the track down keeps the prototype's
                              // inline anatomy instead of overflowing.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerRight,
                                child: segmented,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              R9SectionHead(
                label: l.tags,
                topPadding: 10,
                action: R9TextAction(
                  label: l.tagHeadAction(tags.isNotEmpty),
                  icon: scopeThis ? Icons.lock_outline : null,
                  onPressed: scopeThis
                      ? () =>
                            _showSnack(context, l.seriesFieldLockedFor(l.tags))
                      : () => _editTags(context, ref, tags),
                ),
              ),
              _TagsRow(
                tags: tags,
                l: l,
                mobile: mobile,
                onRemove: scopeThis
                    ? null
                    : (tag) => _removeTag(context, ref, tag),
              ),
              // The prototype lists every plan segment with its own cancel;
              // a count alone left users unable to release a slot they no
              // longer meant to hold. Its head action is a bare text link:
              // `新增` once a block exists, `+ 安排时间` while the list is empty.
              R9SectionHead(
                label: l.planExecution,
                // detail.js `.section-h .ct` on an occurrence: `仅 12/6 这一次`.
                count: scopeThis && occurrenceDate != null
                    ? l.planHeadOccurrence(l.monthDayShort(occurrenceDate))
                    : null,
                action: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 建议时间 is a product addition (the prototype has no free
                    // slot search); it stays a quiet text link beside 新增.
                    R9TextAction(
                      label: l.suggestTimes,
                      onPressed: () => _suggestPlan(context, ref),
                    ),
                    const SizedBox(width: 16),
                    R9TextAction(
                      label: l.planHeadAction(plans.isNotEmpty),
                      onPressed: () => _arrange(context, ref, due: due),
                    ),
                  ],
                ),
              ),
              _PlansSection(
                plans: plans,
                l: l,
                busy: _busy,
                busyPlanIds: _cancellingPlanIds,
                emptyHint: scopeThis ? l.noPlansThisOccurrence : null,
                onEdit: (plan) => _reschedulePlan(context, ref, plan),
                onCancel: (plan) => _cancelPlan(context, ref, plan),
              ),
              // Subtasks were intentionally moved above 时间 (§27.8).
              // Remaining prototype order: 计划执行 → 内容 → 附件.
              R9SectionHead(
                label: l.content,
                // detail.js `.section-h .ct` on an occurrence: `整个系列`.
                count: scopeThis ? l.seriesContentCount : null,
              ),
              _NotesBox(
                notes: todo.description,
                placeholder: l.notesHint,
                enabled: !scopeThis,
                onTap: () => _editNotes(context, ref, todo.description),
                onLockedTap: scopeThis
                    ? () => _showSnack(context, l.seriesFieldLockedFor(l.notes))
                    : null,
              ),
              _DetailField(
                label: l.effort,
                value: l.effortText(todo.effortMinutes),
                icon: Icons.hourglass_empty,
                mutedValue: normalizeEffortMinutes(todo.effortMinutes) == null,
                locked: scopeThis,
                onTap: scopeThis
                    ? () =>
                          _showSnack(context, l.seriesFieldLockedFor(l.effort))
                    : () => _editEffort(context, ref),
              ),
              R9SectionHead(
                label: l.attachments,
                action: R9TextAction(
                  label: l.attachHeadAction,
                  icon: scopeThis ? Icons.lock_outline : Icons.add,
                  onPressed: scopeThis
                      ? () => _showSnack(
                          context,
                          l.seriesFieldLockedFor(l.attachments),
                        )
                      : () => _addAttachment(context, ref),
                ),
              ),
              _AttachmentSection(
                attachments: attachments,
                l: l,
                onOpen: (attachment) =>
                    openR9Attachment(context, ref, attachment),
                onRemove: scopeThis
                    ? null
                    : (attachment) =>
                          _removeAttachment(context, ref, attachment),
              ),
              const SizedBox(height: 18),
              Text(
                l.metaLine(
                  l.dateAndClock(todo.createdAt),
                  l.dateAndClock(todo.updatedAt),
                ),
                style: R9Type.micro.copyWith(color: ds.faint),
              ),
              const SizedBox(height: 3),
              Text(
                '${l.space}: $spaceName · ${l.createdBy} ${l.actorLabel(todo.createdBy)} · '
                '${l.lastModifiedBy} ${l.actorLabel(todo.lastModifiedBy)}',
                style: R9Type.micro.copyWith(color: ds.faint),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        // detail.js keeps the scope note outside `.dp-body`, between the
        // scroll area and `.dp-foot`: a pinned `.dp-note` strip, so the scope
        // reminder stays visible no matter how far the body is scrolled. Only
        // the occurrence carries one — the series entry's own fields already
        // say what they are.
        if (endInfo != null)
          _DetailNoteBar(
            tone: _DetailNoteTone.warn,
            text: endInfo.hasEnded
                ? l.seriesHasEnded
                : endInfo.isLast
                ? l.seriesLastOne
                : l.seriesRemaining(endInfo.remaining),
            action: l.extendSeries,
            actionEnabled: !_busy,
            onAction: () => _extendSeries(context, ref),
          ),
        if (occurrenceId != null)
          _DetailNoteBar(
            text: l.thisOccurrenceCompletionNote,
            action: l.switchToSeries,
            onAction: () =>
                ref.read(r9WorkspaceProvider.notifier).openTodo(todo.id),
          ),
        _TodoDetailFooter(
          done: done,
          mobile: mobile,
          busy: _busy,
          // detail.js U122: the series entry has no single completion state —
          // its primary is a neutral 选择实例 that then acts on the chosen
          // occurrence; only a concrete occurrence shows 完成 / 取消完成.
          seriesEntry: recurring && occurrenceId == null,
          onToggle: () => _toggle(context, ref, done),
          onPickOccurrence: () => _pickOccurrenceToComplete(context, ref),
          onArrange: () => _arrange(context, ref, due: due),
          onEdit: () => _edit(context, ref),
          onTrash: () => _delete(context, ref),
          onPinTop: occurrenceId != null || r9TodoPinnedTop(todo)
              ? null
              : () => _setPin(context, ref, TodoPinPosition.top),
          onPinBottom: occurrenceId != null || r9TodoPinnedBottom(todo)
              ? null
              : () => _setPin(context, ref, TodoPinPosition.bottom),
          onUnpin: occurrenceId != null || !r9TodoPinned(todo)
              ? null
              : () => _setPin(context, ref, null),
          isOccurrence: occurrenceId != null,
          recurring: recurring,
          // A completed occurrence is history: neither skipping it nor
          // cutting the series at it may erase the completion record.
          onSkipOccurrence: occurrenceId == null || done
              ? null
              : () => _skipOccurrence(context, ref, occurrenceId!),
          onDeleteFollowing: occurrenceId == null || done
              ? null
              : () => _deleteThisAndFollowing(context, ref, occurrenceId!),
          onEndSeries: recurring ? () => _endSeries(context, ref) : null,
          onViewSeries: occurrenceId == null
              ? null
              : () => ref.read(r9WorkspaceProvider.notifier).openTodo(todo.id),
          // detail.js `.dp-foot .scope` uses the short day: `完成只作用于 12/6`.
          scopeNote: occurrenceId == null || occurrenceDate == null
              ? null
              : l.completionOnlyThis(l.monthDayShort(occurrenceDate)),
          strings: l,
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    await showTodoEditor(context, ref, todo: todo, occurrenceId: occurrenceId);
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final l = R9EditorStrings.of(context);
    final value = await _textInputDialog(
      context,
      title: l.editTitle,
      initial: current,
      hint: l.titleHintTodo,
    );
    if (!context.mounted) return;
    final summary = value?.trim() ?? '';
    if (summary.isEmpty || summary == current) return;
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          summary: Value(summary),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: rename todo failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _editNotes(
    BuildContext context,
    WidgetRef ref,
    String? current,
  ) async {
    final l = R9EditorStrings.of(context);
    final value = await _textInputDialog(
      context,
      title: l.editNotes,
      initial: current ?? '',
      hint: l.notesHint,
      multiline: true,
    );
    if (!context.mounted || value == null) return;
    final notes = value.trim();
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          description: Value(notes.isEmpty ? null : notes),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: edit notes failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _changeDue(
    BuildContext context,
    WidgetRef ref,
    DateTime? due,
    bool hasTime,
  ) async {
    final l = R9EditorStrings.of(context);
    if (occurrenceId != null) {
      _showSnack(context, l.seriesFieldLocked);
      return;
    }
    final now = DateTime.now();
    final value = await showR9DuePicker(
      context,
      initial: R9DueValue(due, hasTime),
      base: DateTime(now.year, now.month, now.day),
    );
    if (value == null || !context.mounted) return;
    final date = value.date;
    final stored = date == null
        ? null
        : value.hasTime
        ? date
        : DateTime(date.year, date.month, date.day);
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          dueDate: Value(stored),
          dueHasTime: Value(date == null ? null : value.hasTime),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: change due failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _pickCalendar(BuildContext context, WidgetRef ref) async {
    final l = R9EditorStrings.of(context);
    if (occurrenceId != null) {
      _showSnack(context, l.seriesFieldLocked);
      return;
    }
    final picked = await showR9CalendarPicker(
      context,
      ref,
      selected: todo.calendarId,
    );
    if (!context.mounted || picked == null || picked == todo.calendarId) {
      return;
    }
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          calendarId: Value(picked),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: change calendar failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _editTags(
    BuildContext context,
    WidgetRef ref,
    List<Tag> current,
  ) async {
    final l = R9EditorStrings.of(context);
    if (occurrenceId != null) {
      _showSnack(context, l.seriesFieldLocked);
      return;
    }
    final initial = current.map((tag) => tag.id).toSet();
    final picked = await showR9TagEditor(context, ref, initial: initial);
    if (!context.mounted || picked == null) return;
    try {
      for (final id in initial.difference(picked)) {
        await ref.read(removeTagFromTodoProvider)(todoId: todo.id, tagId: id);
      }
      for (final id in picked.difference(initial)) {
        await ref.read(addTagToTodoProvider)(todoId: todo.id, tagId: id);
      }
    } catch (error) {
      debugPrint('r9 detail: edit tags failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _addAttachment(BuildContext context, WidgetRef ref) async {
    final l = R9EditorStrings.of(context);
    if (occurrenceId != null) {
      _showSnack(context, l.seriesFieldLocked);
      return;
    }
    try {
      final draft = await r9PickAttachmentDraft();
      if (draft == null || !context.mounted) return;
      await ref.read(createAttachmentProvider)(
        parentType: 'todo',
        parentId: todo.id,
        fileName: draft.fileName,
        mimeType: draft.mimeType,
        bytes: draft.bytes,
        sourcePath: draft.sourcePath,
      );
    } catch (error) {
      debugPrint('r9 detail: add attachment failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _editEffort(BuildContext context, WidgetRef ref) async {
    final l = R9EditorStrings.of(context);
    final picked = await showR9EffortPicker(
      context,
      initial: normalizeEffortMinutes(todo.effortMinutes),
    );
    if (picked == null || !context.mounted) return;
    final value = normalizeEffortMinutes(picked);
    if (value == normalizeEffortMinutes(todo.effortMinutes)) return;
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          effortMinutes: Value(value),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: edit effort failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _setPriority(
    BuildContext context,
    WidgetRef ref,
    int priority,
  ) async {
    if (priority == todo.priority) return;
    try {
      await ref.read(updateTodoProvider)(
        todo.id,
        TodosCompanion(
          priority: Value(priority),
          updatedAt: Value(DateTime.now()),
        ),
      );
    } catch (error) {
      debugPrint('r9 detail: set priority failed: $error');
      if (context.mounted) {
        final l = R9EditorStrings.of(context);
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool done) =>
      _runGuarded(() async {
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l = R9EditorStrings.of(context);
        final toggle = container.read(toggleTodoProvider);
        final todoId = todo.id;
        final summary = todo.summary;
        final result = await toggleTodoCompletion(
          context,
          ref,
          todo: todo,
          completed: !done,
          occurrenceId: occurrenceId,
        );
        if (!result.changed) return;
        final undoOccurrenceId = result.occurrenceId;
        _showUndoSnack(
          messenger,
          done ? r9s.markedIncomplete(summary) : r9s.completedNamed(summary),
          l.undo,
          () => toggle(
            id: todoId,
            isCompleted: done,
            occurrenceId: undoOccurrenceId,
            undo: true,
          ),
          errorMessage: l.completionFailed,
        );
      });

  /// detail.js `pickOccurrence(..., mode: 'complete')`: the series footer's
  /// 选择实例 asks which date to complete, then completes exactly that one.
  Future<void> _pickOccurrenceToComplete(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final selected = await showR9OccurrencePicker(context, ref, todo: todo);
    if (selected == null || !context.mounted) return;
    await toggleTodoCompletion(
      context,
      ref,
      todo: todo,
      completed: true,
      occurrenceId: selected.occurrenceId,
    );
  }

  Future<void> _arrange(
    BuildContext context,
    WidgetRef ref, {
    DateTime? due,
  }) async {
    final l = R9EditorStrings.of(context);
    var target = occurrenceId;
    var targetDate = due;
    if (target == null && r9TodoRecurring(todo)) {
      final selected = await showR9OccurrencePicker(context, ref, todo: todo);
      if (selected == null || !context.mounted) return;
      target = selected.occurrenceId;
      targetDate = _occurrenceDate(selected) ?? due;
    }
    try {
      await showArrangeSheet(
        context,
        ref,
        todo: todo,
        occurrenceId: target,
        date: targetDate,
      );
    } catch (error) {
      debugPrint('r9 detail: arrange failed: $error');
      if (context.mounted) _showSnack(context, l.actionFailed);
    }
  }

  /// Deterministic free slots first, an optional model ranking second: the
  /// availability is never invented by the model, so the list is honest even
  /// with no AI configured.
  Future<void> _suggestPlan(BuildContext context, WidgetRef ref) async {
    final l = R9EditorStrings.of(context);
    final now = DateTime.now();
    // A series entry has no single deadline; choose the occurrence first so
    // the suggestion is computed against the instance the user means, and so
    // the write below does not ask the same question again.
    var targetOccurrence = occurrenceId;
    ProjectedTaskInstance? pickedInstance;
    if (r9TodoRecurring(todo) && targetOccurrence == null) {
      pickedInstance = await showR9OccurrencePicker(context, ref, todo: todo);
      if (pickedInstance == null || !context.mounted) return;
      targetOccurrence = pickedInstance.occurrenceId;
    }
    final resolved =
        pickedInstance?.occurrence ??
        (targetOccurrence == null
            ? null
            : resolveTodoOccurrence(todo, targetOccurrence));
    final due = resolved != null ? r9OccurrenceDue(resolved) : todo.dueDate;
    final hasTime = resolved != null
        ? r9OccurrenceHasTime(resolved)
        : r9TodoHasTime(todo);
    // The search stops at the deadline: a free slot after "must be done by"
    // is not a useful suggestion. An already-past deadline falls back to the
    // ordinary planning week rather than an empty range.
    var rangeEnd = now.add(const Duration(days: 7));
    if (due != null && due.isAfter(now)) {
      final deadlineEnd = hasTime ? due : due.add(const Duration(days: 1));
      if (deadlineEnd.isBefore(rangeEnd)) rangeEnd = deadlineEnd;
    }
    final List<Map<String, dynamic>> slots;
    try {
      slots = await ref.read(suggestTimeSlotsProvider)(
        taskDescription: todo.summary,
        rangeStart: now,
        rangeEnd: rangeEnd,
        effortMinutes: todo.effortMinutes,
      );
    } catch (error) {
      debugPrint('r9 detail: suggest slots failed: $error');
      if (context.mounted) _showSnack(context, l.actionFailed);
      return;
    }
    if (!context.mounted) return;
    if (slots.isEmpty) {
      _showSnack(context, l.noFreeSlots);
      return;
    }
    final picked = await showR9Sheet<Map<String, dynamic>>(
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
                      l.suggestedSlots,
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
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final slot in slots)
                      Builder(
                        builder: (_) {
                          final start = DateTime.tryParse(
                            '${slot['start']}',
                          )?.toLocal();
                          final end = DateTime.tryParse(
                            '${slot['end']}',
                          )?.toLocal();
                          if (start == null || end == null) {
                            return const SizedBox.shrink();
                          }
                          final reason = slot['reason'];
                          return InkWell(
                            onTap: () => Navigator.of(sheetContext).pop(slot),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  Icon(R9Icons.plan, size: 14, color: ds.muted),
                                  const SizedBox(width: 9),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          l.planRange(start, end),
                                          style: R9Type.body.copyWith(
                                            fontSize: 13,
                                            color: ds.ink2,
                                          ),
                                        ),
                                        Text(
                                          reason is String &&
                                                  reason.isNotEmpty &&
                                                  reason !=
                                                      'Available free slot'
                                              ? reason
                                              : l.freeSlot,
                                          style: R9Type.micro.copyWith(
                                            color: ds.muted,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
    if (picked == null || !context.mounted) return;
    final start = DateTime.tryParse('${picked['start']}')?.toLocal();
    final end = DateTime.tryParse('${picked['end']}')?.toLocal();
    if (start == null || end == null) return;
    // The list is computed against busy time; re-check right before the write
    // so a slot taken in between is not double-booked.
    try {
      final free = await ref.read(validateSlotAvailabilityProvider)(
        start: start,
        end: end,
      );
      if (!context.mounted) return;
      if (!free) {
        _showSnack(context, l.slotBusy);
        return;
      }
      await ref.read(createTaskAllocationProvider)(
        todoId: todo.id,
        startAt: start,
        endAt: end,
        occurrenceId: targetOccurrence,
      );
      if (!context.mounted) return;
      _showSnack(context, l.planRange(start, end));
    } catch (error) {
      debugPrint('r9 detail: validate/accept suggested slot failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _aiBreakdown(BuildContext context, WidgetRef ref) async {
    final l = R9EditorStrings.of(context);
    final aiEnabled =
        ref
            .read(featureFlagsProvider)
            .valueOrNull
            ?.isEnabled(FeatureFlag.aiAssistant) ??
        false;
    if (!aiEnabled) return;
    final List<String> titles;
    try {
      titles = await ref.read(suggestTaskBreakdownProvider)(todo.summary);
    } catch (error) {
      debugPrint('r9 detail: ai breakdown failed: $error');
      if (context.mounted) _showSnack(context, l.aiBreakdownFailed);
      return;
    }
    if (!context.mounted) return;
    final cleaned = titles
        .map((title) => title.trim())
        .where((title) => title.isNotEmpty)
        .toList();
    if (cleaned.isEmpty) {
      _showSnack(context, l.breakdownEmpty);
      return;
    }
    final selected = <int>{for (var i = 0; i < cleaned.length; i++) i};
    final confirmed = await showR9Sheet<bool>(
      context,
      desktopDialog: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final ds = sheetContext.r9;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                  child: Text(
                    l.aiBreakdown,
                    style: R9Type.sheetTitle.copyWith(color: ds.ink),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Text(
                    l.breakdownIntro,
                    style: R9Type.meta.copyWith(color: ds.muted),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < cleaned.length; i++)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                            child: Row(
                              children: [
                                R9Check(
                                  done: selected.contains(i),
                                  semanticLabel: cleaned[i],
                                  onTap: () => setSheetState(() {
                                    if (!selected.remove(i)) selected.add(i);
                                  }),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    cleaned[i],
                                    style: R9Type.body.copyWith(
                                      fontSize: 13,
                                      color: ds.ink2,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                  child: Row(
                    children: [
                      const Spacer(),
                      R9Button(
                        label: l.cancel,
                        variant: R9ButtonVariant.ghost,
                        onPressed: () => Navigator.of(sheetContext).pop(false),
                      ),
                      const SizedBox(width: 8),
                      R9Button(
                        label: l.breakdownConfirm,
                        variant: R9ButtonVariant.primary,
                        onPressed: selected.isEmpty
                            ? null
                            : () => Navigator.of(sheetContext).pop(true),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true || !context.mounted) return;
    final chosen = [
      for (var i = 0; i < cleaned.length; i++)
        if (selected.contains(i)) cleaned[i],
    ];
    if (chosen.isEmpty) return;
    try {
      // One transaction for the whole breakdown: an interrupted write must
      // not leave half of the suggested subtasks behind.
      final db = ref.read(databaseProvider);
      await RecordScope.run(db, (tx) async {
        for (final title in chosen) {
          await ref.read(createTodoProvider)(
            calendarId: todo.calendarId,
            summary: title,
            priority: 0,
            status: 'NEEDS-ACTION',
            parentId: todo.id,
            spaceId: _normalizedSubtaskSpace(todo),
          );
        }
      });
      if (!context.mounted) return;
      _showSnack(context, l.breakdownAdded(chosen.length));
    } catch (error) {
      debugPrint('r9 detail: create broken-down subtasks failed: $error');
      if (context.mounted) _showSnack(context, l.saveFailed);
    }
  }

  Future<void> _reschedulePlan(
    BuildContext context,
    WidgetRef ref,
    TaskAllocation plan,
  ) async {
    final l = R9EditorStrings.of(context);
    try {
      await showArrangeSheet(
        context,
        ref,
        todo: todo,
        occurrenceId: plan.occurrenceId,
        editing: plan,
      );
    } catch (error) {
      debugPrint('r9 detail: reschedule plan failed: $error');
      if (context.mounted) _showSnack(context, l.actionFailed);
    }
  }

  Future<void> _cancelPlan(
    BuildContext context,
    WidgetRef ref,
    TaskAllocation plan,
  ) async {
    if (_busy || _cancellingPlanIds.contains(plan.id)) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = R9EditorStrings.of(context);
    final restore = container.read(restoreTaskAllocationProvider);
    final cancel = container.read(cancelTaskAllocationProvider);
    final planId = plan.id;
    setState(() => _cancellingPlanIds.add(planId));
    try {
      await cancel(planId);
      // Undo restores the same row — id, sync identity and occurrence — not
      // a look-alike block with a fresh id.
      _showUndoSnack(
        messenger,
        l.planCancelled,
        l.undo,
        () => restore(planId),
        errorMessage: l.actionFailed,
      );
    } catch (error) {
      debugPrint('r9 detail: cancel plan failed: $error');
      _showSnackOn(messenger, l.planCancelledFailed);
    } finally {
      if (mounted) setState(() => _cancellingPlanIds.remove(planId));
    }
  }

  Future<void> _setPin(
    BuildContext context,
    WidgetRef ref,
    TodoPinPosition? position,
  ) => _runGuarded(() async {
    final l = R9EditorStrings.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(setTodoPinProvider)(todo.id, position);
      _showSnackOn(messenger, switch (position) {
        TodoPinPosition.top => l.pinnedToTop,
        TodoPinPosition.bottom => l.pinnedToBottom,
        null => l.unpinned,
      });
    } catch (error) {
      debugPrint('r9 detail: set pin failed: $error');
      _showSnackOn(messenger, l.actionFailed);
    }
  });

  Future<void> _delete(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l = R9EditorStrings.of(context);
        final restore = container.read(restoreTodoProvider);
        final delete = container.read(deleteTodoProvider);
        final workspace = container.read(r9WorkspaceProvider.notifier);
        final todoId = todo.id;
        final summary = todo.summary;
        try {
          await delete(todoId);
          workspace.closeDetail();
          _showUndoSnack(
            messenger,
            l.movedToTrashNamed(summary),
            l.undo,
            () => restore(todoId),
            errorMessage: l.actionFailed,
          );
        } catch (error) {
          debugPrint('r9 detail: todo delete failed: $error');
          _showSnackOn(messenger, l.deleteFailed);
        }
      });

  /// On an occurrence, the destructive action settles that instance only.
  /// The series row, its rule and every other date are untouched.
  Future<void> _skipOccurrence(
    BuildContext context,
    WidgetRef ref,
    String occurrenceId,
  ) => _runGuarded(() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = R9EditorStrings.of(context);
    final skip = container.read(skipTodoInstanceProvider);
    final workspace = container.read(r9WorkspaceProvider.notifier);
    final todoId = todo.id;
    final summary = todo.summary;
    try {
      await skip(todoId: todoId, occurrenceId: occurrenceId, skipped: true);
      workspace.closeDetail();
      _showUndoSnack(
        messenger,
        l.skippedThisOccurrence(summary),
        l.undo,
        () => skip(todoId: todoId, occurrenceId: occurrenceId, skipped: false),
        errorMessage: l.actionFailed,
      );
    } catch (error) {
      debugPrint('r9 detail: skip occurrence failed: $error');
      _showSnackOn(messenger, l.actionFailed);
    }
  });

  /// "Delete this and following": cuts the rule before this occurrence. The
  /// earlier history stays; this is not undoable, so it asks first.
  Future<void> _deleteThisAndFollowing(
    BuildContext context,
    WidgetRef ref,
    String occurrenceId,
  ) => _runGuarded(() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = R9EditorStrings.of(context);
    final ok = await _confirmScopeAction(
      context,
      title: l.deleteThisAndFollowingTitle,
      body: l.deleteThisAndFollowingBody,
      action: l.deleteThisAndFollowing,
    );
    if (!ok || !mounted) return;
    final deleteFollowing = container.read(deleteTodoThisAndFollowingProvider);
    final workspace = container.read(r9WorkspaceProvider.notifier);
    final todoId = todo.id;
    try {
      await deleteFollowing(todoId: todoId, occurrenceId: occurrenceId);
      workspace.closeDetail();
      _showSnackOn(messenger, l.deletedThisAndFollowing);
    } catch (error) {
      debugPrint('r9 detail: delete this and following failed: $error');
      _showSnackOn(messenger, _detailBusinessError(l, error, l.actionFailed));
    }
  });

  /// "End series (keep history)": stops new occurrences without deleting any
  /// record. It cannot be undone, so it asks first.
  Future<void> _endSeries(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l = R9EditorStrings.of(context);
        final ok = await _confirmScopeAction(
          context,
          title: l.endSeriesTitle,
          body: l.endSeriesBody,
          action: l.endSeriesKeepHistory,
        );
        if (!ok || !mounted) return;
        final endSeries = container.read(endTodoSeriesProvider);
        final workspace = container.read(r9WorkspaceProvider.notifier);
        final todoId = todo.id;
        final hadOccurrence = occurrenceId != null;
        try {
          final outcome = await endSeries(todoId: todoId);
          if (hadOccurrence) {
            workspace.closeDetail();
          }
          _showSnackOn(
            messenger,
            outcome.deleted ? l.endSeriesDeleted : l.seriesEndedKept,
          );
        } catch (error) {
          debugPrint('r9 detail: end series failed: $error');
          _showSnackOn(messenger, l.actionFailed);
        }
      });

  /// §13.5.3: extend a bounded series by three occurrences.
  Future<void> _extendSeries(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final l = R9EditorStrings.of(context);
        final messenger = ScaffoldMessenger.maybeOf(context);
        try {
          final ok = await ref.read(extendTodoSeriesProvider)(
            todoId: todo.id,
            additional: 3,
          );
          _showSnackOn(
            messenger,
            ok ? l.extendedSeries(3) : l.extendSeriesFailed,
          );
        } catch (error) {
          debugPrint('r9 detail: extend series failed: $error');
          _showSnackOn(messenger, l.extendSeriesFailed);
        }
      });

  Future<bool> _confirmScopeAction(
    BuildContext context, {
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
            child: Text(action, style: TextStyle(color: ctx.r9.danger)),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _removeTag(BuildContext context, WidgetRef ref, Tag tag) =>
      _runGuarded(() async {
        final l = R9EditorStrings.of(context);
        if (occurrenceId != null) {
          _showSnack(context, l.seriesFieldLocked);
          return;
        }
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final addTag = container.read(addTagToTodoProvider);
        final removeTag = container.read(removeTagFromTodoProvider);
        final todoId = todo.id;
        final tagId = tag.id;
        try {
          await removeTag(todoId: todoId, tagId: tagId);
          _showUndoSnack(
            messenger,
            l.tagRemoved,
            l.undo,
            () => addTag(todoId: todoId, tagId: tagId),
            errorMessage: l.actionFailed,
          );
        } catch (error) {
          debugPrint('r9 detail: remove todo tag failed: $error');
          _showSnackOn(messenger, l.actionFailed);
        }
      });

  Future<void> _removeAttachment(
    BuildContext context,
    WidgetRef ref,
    Attachment attachment,
  ) => _runGuarded(() async {
    final l = R9EditorStrings.of(context);
    if (occurrenceId != null) {
      _showSnack(context, l.seriesFieldLocked);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(deleteAttachmentProvider)(attachment.id);
      _showSnackOn(messenger, l.attachmentRemoved);
    } catch (error) {
      debugPrint('r9 detail: remove todo attachment failed: $error');
      _showSnackOn(messenger, l.actionFailed);
    }
  });
}

/// Fixed footer: the two primary actions stay reachable at any scroll position;
/// low-frequency actions live under ⋯ (SPEC §11.4).
class _TodoDetailFooter extends StatelessWidget {
  const _TodoDetailFooter({
    required this.done,
    required this.mobile,
    required this.onToggle,
    required this.onPickOccurrence,
    required this.onArrange,
    required this.onEdit,
    required this.onTrash,
    required this.onViewSeries,
    required this.strings,
    this.busy = false,
    this.onPinTop,
    this.onPinBottom,
    this.onUnpin,
    this.isOccurrence = false,
    this.recurring = false,
    this.onSkipOccurrence,
    this.onDeleteFollowing,
    this.onEndSeries,
    this.seriesEntry = false,
    this.scopeNote,
  });

  final bool done;
  final bool mobile;
  final bool busy;

  /// True on a concrete occurrence: the destructive action settles that
  /// instance ("skip") while the series-delete label names the whole series.
  final bool isOccurrence;
  final bool recurring;
  final VoidCallback? onSkipOccurrence;

  /// "Delete this and following", offered on an occurrence of a series.
  final VoidCallback? onDeleteFollowing;

  /// "End series (keep history)", offered on every view of a recurring to-do.
  final VoidCallback? onEndSeries;

  /// True on a recurring series opened from its list entry: the primary asks
  /// which instance to complete instead of claiming a series-wide state.
  final bool seriesEntry;
  final VoidCallback onToggle;
  final VoidCallback onPickOccurrence;
  final VoidCallback onArrange;
  final VoidCallback onEdit;
  final VoidCallback onTrash;
  final VoidCallback? onViewSeries;
  final R9EditorStrings strings;

  /// R12 P3 pinning: a concrete row offers top/bottom; a pinned row offers
  /// unpin. Occurrence views pass null (a pin lives on the series row).
  final VoidCallback? onPinTop;
  final VoidCallback? onPinBottom;
  final VoidCallback? onUnpin;

  /// detail.js `.dp-foot .scope`: on an occurrence, `完成只作用于 12/7`.
  final String? scopeNote;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    // `.m-scroll>.dp-foot .btn` is 44px on the phone; `.dp-foot .btn` stays
    // 32px on desktop. The prototype's 完成 / 取消完成 is a plain label (the
    // footer already says what the primary does — no check glyph).
    final height = mobile ? 44.0 : 32.0;
    final primary = R9Button(
      // detail.js U122: a series entry's primary is a neutral
      // `选择实例`, not a 完成 that cannot apply to the whole series.
      label: seriesEntry
          ? strings.chooseOccurrence
          : (done ? strings.markIncomplete : strings.markComplete),
      variant: R9ButtonVariant.primary,
      height: height,
      onPressed: busy ? null : (seriesEntry ? onPickOccurrence : onToggle),
    );
    final arrange = R9Button(
      label: strings.arrange,
      icon: R9Icons.plan,
      height: height,
      onPressed: busy ? null : onArrange,
    );
    final menu = PopupMenuButton<String>(
      enabled: !busy,
      tooltip: strings.moreActions,
      icon: Icon(Icons.more_horiz, size: 18, color: busy ? ds.faint : ds.muted),
      onSelected: (value) {
        switch (value) {
          case 'series':
            onViewSeries?.call();
          case 'skip':
            onSkipOccurrence?.call();
          case 'following':
            onDeleteFollowing?.call();
          case 'end':
            onEndSeries?.call();
          case 'pinTop':
            onPinTop?.call();
          case 'pinBottom':
            onPinBottom?.call();
          case 'unpin':
            onUnpin?.call();
          case 'edit':
            onEdit();
          case 'trash':
            onTrash();
        }
      },
      itemBuilder: (context) => [
        if (onViewSeries != null)
          PopupMenuItem(value: 'series', child: Text(strings.viewSeries)),
        if (onPinTop != null)
          PopupMenuItem(value: 'pinTop', child: Text(strings.pinToTop)),
        if (onPinBottom != null)
          PopupMenuItem(value: 'pinBottom', child: Text(strings.pinToBottom)),
        if (onUnpin != null)
          PopupMenuItem(value: 'unpin', child: Text(strings.unpin)),
        if (isOccurrence && onSkipOccurrence != null)
          PopupMenuItem(value: 'skip', child: Text(strings.skipThisOccurrence)),
        if (isOccurrence && onDeleteFollowing != null)
          PopupMenuItem(
            value: 'following',
            child: Text(
              strings.deleteThisAndFollowing,
              style: TextStyle(color: ds.danger),
            ),
          ),
        if (recurring && onEndSeries != null)
          PopupMenuItem(
            value: 'end',
            child: Text(strings.endSeriesKeepHistory),
          ),
        PopupMenuItem(value: 'edit', child: Text(strings.edit)),
        PopupMenuItem(
          value: 'trash',
          child: Text(
            // An occurrence's trash action can only mean the whole series;
            // say so instead of letting "Move to trash" imply this date.
            recurring ? strings.deleteSeries : strings.moveToTrash,
            style: TextStyle(color: ds.danger),
          ),
        ),
      ],
    );
    final scope = scopeNote == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: ds.surface,
              border: Border.all(color: ds.line),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              scopeNote!,
              style: R9Type.micro.copyWith(fontSize: 10.5, color: ds.muted),
            ),
          );
    // The action pair is scaled down only when it genuinely cannot fit. The
    // frozen prototype's Chinese labels fit the 400px pane, but English
    // ("Choose occurrence", "Arrange") can outgrow it; a FittedBox keeps the
    // buttons on one row instead of letting the RenderFlex overflow.
    final actions = Align(
      alignment: Alignment.centerLeft,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [primary, const SizedBox(width: 8), arrange],
        ),
      ),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 12, mobile ? 12 : 10),
      decoration: BoxDecoration(
        color: ds.bg,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // English labels are wider than the frozen Chinese prototype. In a
          // 400px pane the scope pill squeezed the buttons into overflow, so
          // the pill moves to its own line while the actions keep the row.
          if (scope == null || constraints.maxWidth >= 420) {
            return Row(
              children: [
                Expanded(child: actions),
                if (scope != null) ...[scope, const SizedBox(width: 4)],
                menu,
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerRight, child: scope),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(child: actions),
                  menu,
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Event detail is the editor: one primary time action, everything rare under
/// ⋯. There is no second bottom "Edit" form (SPEC §12.2).
class _EventDetailFooter extends StatelessWidget {
  const _EventDetailFooter({
    required this.mobile,
    required this.recurring,
    required this.isOccurrence,
    required this.onChangeTime,
    required this.onDeleteOccurrence,
    required this.onDeleteSeries,
    required this.onEditMore,
    required this.onViewSeries,
    required this.strings,
    this.busy = false,
    this.scopeNote,
  });

  final bool mobile;
  final bool recurring;
  final bool isOccurrence;
  final bool busy;
  final VoidCallback? onChangeTime;
  final VoidCallback? onDeleteOccurrence;
  final VoidCallback onDeleteSeries;
  final VoidCallback onEditMore;
  final VoidCallback? onViewSeries;
  final R9EditorStrings strings;

  /// detail.js `.dp-foot .scope`: the instance's real span, always shown —
  /// `12 月 6 日 – 12 月 9 日 · 全天`.
  final String? scopeNote;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final changeTime = R9Button(
      label: strings.changeTime,
      icon: R9Icons.event,
      // `.m-scroll>.dp-foot .btn` lifts the phone action to 44px.
      height: mobile ? 44 : null,
      onPressed: busy ? null : onChangeTime,
    );
    final deleteOccurrence = isOccurrence && onDeleteOccurrence != null
        ? R9Button(
            label: strings.deleteThisOccurrence,
            height: mobile ? 44 : null,
            onPressed: busy ? null : onDeleteOccurrence,
          )
        : null;
    final menu = PopupMenuButton<String>(
      enabled: !busy,
      tooltip: strings.moreActions,
      icon: Icon(Icons.more_horiz, size: 18, color: busy ? ds.faint : ds.muted),
      onSelected: (value) {
        switch (value) {
          case 'series':
            onViewSeries?.call();
          case 'occurrence':
            onDeleteOccurrence?.call();
          case 'more':
            onEditMore();
          case 'delete':
            onDeleteSeries();
        }
      },
      itemBuilder: (context) => [
        if (onViewSeries != null)
          PopupMenuItem(value: 'series', child: Text(strings.viewSeries)),
        if (onDeleteOccurrence != null)
          PopupMenuItem(
            value: 'occurrence',
            child: Text(
              strings.deleteThisOccurrence,
              style: TextStyle(color: ds.danger),
            ),
          ),
        PopupMenuItem(value: 'more', child: Text(strings.editMoreFields)),
        PopupMenuItem(
          value: 'delete',
          child: Text(
            recurring ? strings.deleteSeries : strings.moveToTrash,
            style: TextStyle(color: ds.danger),
          ),
        ),
      ],
    );
    final scope = scopeNote == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: ds.surface,
              border: Border.all(color: ds.line),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              scopeNote!,
              style: R9Type.micro.copyWith(fontSize: 10.5, color: ds.muted),
            ),
          );
    final actions = <Widget>[
      // detail.js keeps 改时间 in the footer on an occurrence but disables
      // it — time belongs to the series.
      changeTime,
      if (deleteOccurrence != null) ...[
        const SizedBox(width: 8),
        deleteOccurrence,
      ],
    ];

    return Container(
      padding: EdgeInsets.fromLTRB(16, 10, 12, mobile ? 12 : 10),
      decoration: BoxDecoration(
        color: ds.bg,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // English footer labels ("Change time" + "Delete this occurrence")
          // outgrow a 400px pane; scale the action group down instead of
          // letting the RenderFlex overflow.
          final scaledActions = Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            ),
          );
          if (scope == null || constraints.maxWidth >= 420) {
            return Row(
              children: [
                scaledActions,
                if (scope != null) ...[scope, const SizedBox(width: 4)],
                menu,
              ],
            );
          }
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(alignment: Alignment.centerRight, child: scope),
              const SizedBox(height: 6),
              Row(children: [scaledActions, menu]),
            ],
          );
        },
      ),
    );
  }
}

// ── Event detail ──────────────────────────────────────────────────────────

class _EventDetail extends ConsumerWidget {
  const _EventDetail({
    required this.id,
    required this.occurrenceStart,
    required this.mobile,
  });

  final int id;
  final DateTime? occurrenceStart;
  final bool mobile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = R9EditorStrings.of(context);
    final async = ref.watch(liveEventProvider(id));
    return async.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => _MissingDetail(
        label: l.event,
        mobile: mobile,
        onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
        message: l.eventLoadFailed,
      ),
      data: (event) {
        if (event == null) {
          return _MissingDetail(
            label: l.event,
            mobile: mobile,
            onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
            message: l.eventGone,
          );
        }
        return _EventDetailBody(
          event: event,
          occurrenceStart: occurrenceStart,
          mobile: mobile,
        );
      },
    );
  }
}

class _EventDetailBody extends ConsumerStatefulWidget {
  const _EventDetailBody({
    required this.event,
    required this.occurrenceStart,
    required this.mobile,
  });

  final CalendaEventAdapter event;
  final DateTime? occurrenceStart;
  final bool mobile;

  @override
  ConsumerState<_EventDetailBody> createState() => _EventDetailBodyState();
}

class _EventDetailBodyState extends ConsumerState<_EventDetailBody> {
  bool _busy = false;

  CalendaEventAdapter get event => widget.event;
  DateTime? get occurrenceStart => widget.occurrenceStart;
  bool get mobile => widget.mobile;

  Future<void> _runGuarded(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = R9EditorStrings.of(context);
    final ds = context.r9;
    final today = r9Day(ref.watch(r9ClockProvider));
    final calendars = ref.watch(r9CalendarsProvider);
    final reminders =
        ref.watch(eventRemindersProvider(event.drifId)).valueOrNull ??
        const <Reminder>[];
    final attachments =
        ref.watch(eventAttachmentsProvider(event.drifId)).valueOrNull ??
        const <Attachment>[];
    final tags =
        ref.watch(eventTagsProvider(event.drifId)).valueOrNull ?? const <Tag>[];

    final recurring = event.rrule != null && event.rrule!.isNotEmpty;
    final isOccurrence = recurring && occurrenceStart != null;
    final start = (recurring ? occurrenceStart : null) ?? event.start;
    final duration = event.end.difference(event.start);
    final end = start.add(duration);
    final color =
        event.color ?? r9CalendarColor(calendars, event.calendarId, context);

    return Column(
      children: [
        _DetailHeader(
          label: !recurring
              ? l.event
              : isOccurrence
              ? '${l.event} · ${l.thisOccurrence}'
              : '${l.event} · ${l.series}',
          kindLabel: l.event,
          // detail.js scopeBadge: `系列` on the series entry, `本次 · 12/6` on
          // one occurrence.
          badge: !recurring
              ? null
              : (isOccurrence
                    ? l.occurrenceBadgeShort(l.monthDayShort(start))
                    : l.seriesShort),
          mobile: mobile,
          onClose: () => ref.read(r9WorkspaceProvider.notifier).closeDetail(),
          onEdit: () {},
          editTooltip: '',
          showEdit: false,
        ),
        Expanded(
          child: ListView(
            // base.css `.dp-body {padding:4px 20px 20px}`; the phone's
            // `.m-scroll>.dp-body` starts at 0 and keeps the 16px gutters.
            padding: EdgeInsets.fromLTRB(
              mobile ? 16 : 20,
              mobile ? 0 : 4,
              mobile ? 16 : 20,
              20,
            ),
            children: [
              // detail.js `.dp-title{padding-top:14px}`: the event title sits
              // on its own line, led by a 9px calendar-colour dot (the
              // prototype paints `.dp-title textarea` without a dot, but the
              // event needs its calendar identity at the top; the dot is the
              // same `.sw` mark the calendar row uses).
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 9),
                      child: R9Dot(color: color, size: 9),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: InkWell(
                        onTap: isOccurrence
                            ? () => _showSnack(
                                context,
                                l.seriesFieldLockedFor(l.titleLabel),
                              )
                            : () => _rename(context, ref, event.title),
                        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                        child: Text(
                          event.title,
                          style:
                              (mobile
                                      ? R9Type.detailTitleMobile
                                      : R9Type.detailTitle)
                                  .copyWith(color: ds.ink),
                        ),
                      ),
                    ),
                    // detail.js `.lockhint` on an occurrence: `本次只读`.
                    if (isOccurrence)
                      Padding(
                        padding: const EdgeInsets.only(top: 18, left: 8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: ds.line),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline,
                                size: 9,
                                color: ds.faint,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                l.occurrenceReadOnly,
                                style: R9Type.micro.copyWith(
                                  fontSize: 10,
                                  color: ds.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              // `.dp-sub`: the relative day and duration — `今天 · 1 小时 30
              // 分钟`; indented 32px on desktop (`.padl0` drops it on the
              // phone). The prototype has no chip row here: the series state
              // lives in the head badge and the 时间 section's scopeline, and
              // calendar / all-day / location each have their own field.
              Padding(
                padding: EdgeInsets.only(top: 6, left: mobile ? 0 : 32),
                child: Text(
                  l.detailSubEvent(
                    start,
                    today,
                    event.isAllDay ? l.allDay : r9DurationText(start, end),
                  ),
                  style: R9Type.meta.copyWith(fontSize: 11.5, color: ds.muted),
                ),
              ),
              R9SectionHead(label: l.timeSection),
              // detail.js `.scopeline`: the repeat rule leads 时间, and an
              // occurrence adds `本次日期 12 月 6 日` after it.
              if (recurring)
                _ScopeLine(
                  badge: l.repeatSummary(event.rrule),
                  text: isOccurrence
                      ? l.occurrenceDateLine(l.monthDay(start))
                      : null,
                ),
              // SPEC §12.4: the same Event Time Picker used by the composer —
              // never a Material DatePicker followed by a second TimePicker.
              // detail.js disables both fields on an occurrence: time belongs
              // to the series.
              _DetailField(
                label: l.start,
                value: event.isAllDay
                    ? l.monthDay(start)
                    : '${l.monthDay(start)} ${l.clock(start)}',
                icon: R9Icons.event,
                locked: isOccurrence,
                onTap: isOccurrence
                    ? () => _showSnack(context, l.seriesFieldLockedFor(l.start))
                    : () => _changeTime(context, ref),
              ),
              _DetailField(
                label: l.end,
                value: event.isAllDay
                    ? l.monthDay(end)
                    : '${l.monthDay(end)} ${l.clock(end)}',
                icon: R9Icons.event,
                locked: isOccurrence,
                onTap: isOccurrence
                    ? () => _showSnack(context, l.seriesFieldLockedFor(l.end))
                    : () => _changeTime(context, ref),
              ),
              // detail.js `.field` with `I('sun', 12) 全天` and a `.sw`
              // switch at the right edge — the same 48px row as the fields
              // above it, not a separate padded block.
              InkWell(
                onTap: isOccurrence
                    ? () =>
                          _showSnack(context, l.seriesFieldLockedFor(l.allDay))
                    : null,
                child: Container(
                  constraints: BoxConstraints(
                    minHeight:
                        MediaQuery.sizeOf(context).width <
                            R9Size.desktopBreakpoint
                        ? 52
                        : 48,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: ds.lineSoft)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.wb_sunny_outlined, size: 12, color: ds.faint),
                      const SizedBox(width: 6),
                      Text(
                        l.allDay,
                        style: R9Type.fieldLabel.copyWith(color: ds.muted),
                      ),
                      if (isOccurrence) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.lock_outline, size: 12, color: ds.faint),
                      ],
                      const Spacer(),
                      Opacity(
                        opacity: isOccurrence ? 0.45 : 1,
                        child: R9Switch(
                          value: event.isAllDay,
                          onChanged: isOccurrence
                              ? (_) => _showSnack(
                                  context,
                                  l.seriesFieldLockedFor(l.allDay),
                                )
                              : (value) => _setAllDay(context, ref, value),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _DetailField(
                label: l.repeat,
                value: recurring ? l.repeatSummary(event.rrule) : l.repeatNever,
                icon: R9Icons.repeat,
                mutedValue: !recurring,
                locked: isOccurrence,
                onTap: isOccurrence
                    ? () =>
                          _showSnack(context, l.seriesFieldLockedFor(l.repeat))
                    : () => _edit(context, ref),
              ),
              _DetailField(
                label: l.reminders,
                value: reminders.isEmpty
                    ? l.noReminders
                    : _reminderLine(l, reminders, today),
                icon: R9Icons.reminder,
                mutedValue: reminders.isEmpty,
                // detail.js keeps the reminder editor reachable on an occurrence
                // (reminders hang on the series; the editor states that).
                onTap: () => _edit(context, ref),
              ),
              R9SectionHead(label: l.organizer),
              _DetailField(
                label: l.calendar,
                value: _calendarName(calendars, event.calendarId, l),
                icon: Icons.folder_outlined,
                locked: isOccurrence,
                onTap: isOccurrence
                    ? () => _showSnack(
                        context,
                        l.seriesFieldLockedFor(l.calendar),
                      )
                    : () => _pickCalendar(context, ref),
              ),
              _DetailField(
                label: l.location,
                value: event.location == null || event.location!.isEmpty
                    ? l.noLocation
                    : event.location!,
                icon: Icons.place_outlined,
                mutedValue: event.location == null || event.location!.isEmpty,
                locked: isOccurrence,
                onTap: isOccurrence
                    ? () => _showSnack(
                        context,
                        l.seriesFieldLockedFor(l.location),
                      )
                    : () => _editLocation(context, ref, event.location),
              ),
              R9SectionHead(
                label: l.tags,
                topPadding: 10,
                action: R9TextAction(
                  label: l.tagHeadAction(tags.isNotEmpty),
                  icon: isOccurrence ? Icons.lock_outline : null,
                  onPressed: isOccurrence
                      ? () =>
                            _showSnack(context, l.seriesFieldLockedFor(l.tags))
                      : () => _editTags(context, ref, tags),
                ),
              ),
              _TagsRow(
                tags: tags,
                l: l,
                mobile: mobile,
                onRemove: isOccurrence
                    ? null
                    : (tag) => _removeTag(context, ref, tag),
              ),
              R9SectionHead(label: l.content),
              _NotesBox(
                notes: event.description,
                placeholder: l.notesHint,
                enabled: !isOccurrence,
                onTap: () => _editNotes(context, ref, event.description),
                onLockedTap: isOccurrence
                    ? () => _showSnack(context, l.seriesFieldLockedFor(l.notes))
                    : null,
              ),
              R9SectionHead(
                label: l.attachments,
                action: R9TextAction(
                  label: l.attachHeadAction,
                  icon: isOccurrence ? Icons.lock_outline : Icons.add,
                  onPressed: isOccurrence
                      ? () => _showSnack(
                          context,
                          l.seriesFieldLockedFor(l.attachments),
                        )
                      : () => _edit(context, ref),
                ),
              ),
              _AttachmentSection(
                attachments: attachments,
                l: l,
                onOpen: (attachment) =>
                    openR9Attachment(context, ref, attachment),
                onRemove: isOccurrence
                    ? null
                    : (attachment) =>
                          _removeAttachment(context, ref, attachment),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        // detail.js `note + foot`: the series/occurrence note is a pinned
        // `.dp-note` strip above the footer, not part of the scrolling body.
        // Its link toggles scope (`data-series`), remembering the instance
        // last viewed so 回到本次 lands on the same date.
        if (isOccurrence)
          _DetailNoteBar(
            text: l.eventOccurrenceNote,
            // detail.js: both event notes use the warm `.dp-note` strip
            // (only the todo occurrence note is `.info`).
            tone: _DetailNoteTone.warn,
            action: l.switchToSeriesSettings,
            onAction: () => ref
                .read(r9WorkspaceProvider.notifier)
                .toggleEventSeries(event.drifId),
          )
        else if (recurring)
          _DetailNoteBar(
            text: l.eventSeriesNote,
            tone: _DetailNoteTone.warn,
            action: l.backToOccurrence,
            onAction: () => ref
                .read(r9WorkspaceProvider.notifier)
                .toggleEventSeries(event.drifId, fallbackOccurrence: start),
          ),
        _EventDetailFooter(
          mobile: mobile,
          recurring: recurring,
          isOccurrence: isOccurrence,
          busy: _busy,
          // detail.js `.dp-foot .scope`: the instance's real span, always
          // visible — `12 月 6 日 – 12 月 9 日 · 全天`.
          scopeNote: l.eventFootScope(start, end, event.isAllDay),
          onChangeTime: isOccurrence ? null : () => _changeTime(context, ref),
          onDeleteOccurrence: isOccurrence
              ? () => _deleteOccurrence(context, ref, start)
              : null,
          onDeleteSeries: () => _deleteSeries(context, ref),
          onEditMore: () => _edit(context, ref),
          onViewSeries: isOccurrence
              ? () => ref
                    .read(r9WorkspaceProvider.notifier)
                    .toggleEventSeries(event.drifId)
              : null,
          strings: l,
        ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final recurring = event.rrule != null && event.rrule!.isNotEmpty;
    await showEventEditor(
      context,
      ref,
      event: event,
      occurrenceStart: recurring && occurrenceStart != null
          ? occurrenceStart
          : null,
    );
  }

  Future<void> _writeEvent(
    BuildContext context,
    WidgetRef ref,
    EventsCompanion data,
  ) async {
    final l = R9EditorStrings.of(context);
    try {
      await ref.read(updateEventProvider)(
        event.drifId,
        data.copyWith(updatedAt: Value(DateTime.now())),
      );
    } catch (error) {
      debugPrint('r9 event detail: update failed: $error');
      if (context.mounted) {
        _showSnack(context, _detailBusinessError(l, error, l.saveFailed));
      }
    }
  }

  Future<void> _changeTime(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final recurring = event.rrule != null && event.rrule!.isNotEmpty;
        final start = (recurring ? occurrenceStart : null) ?? event.start;
        final value = await showR9EventTimePicker(
          context,
          start: start,
          end: start.add(event.end.difference(event.start)),
          allDay: event.isAllDay,
          base: DateTime.now(),
        );
        if (value == null || !context.mounted) return;
        await _writeEvent(
          context,
          ref,
          EventsCompanion(
            startDt: Value(value.start),
            endDt: Value(value.end),
            isAllDay: Value(value.allDay),
          ),
        );
      });

  Future<void> _setAllDay(BuildContext context, WidgetRef ref, bool allDay) =>
      _runGuarded(() async {
        if (allDay == event.isAllDay) return;
        final start = event.start;
        final end = event.end;
        final nextStart = allDay
            ? DateTime(start.year, start.month, start.day)
            : DateTime(start.year, start.month, start.day, 9);
        var nextEnd = allDay
            ? DateTime(end.year, end.month, end.day)
            : nextStart.add(const Duration(hours: 1));
        if (!nextEnd.isAfter(nextStart)) {
          nextEnd = allDay
              ? nextStart.add(const Duration(days: 1))
              : nextStart.add(const Duration(hours: 1));
        }
        await _writeEvent(
          context,
          ref,
          EventsCompanion(
            startDt: Value(nextStart),
            endDt: Value(nextEnd),
            isAllDay: Value(allDay),
          ),
        );
      });

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String current,
  ) async {
    final l = R9EditorStrings.of(context);
    final value = await _textInputDialog(
      context,
      title: l.editTitle,
      initial: current,
      hint: l.titleHintEvent,
    );
    if (!context.mounted) return;
    final title = value?.trim() ?? '';
    if (title.isEmpty || title == current) return;
    await _writeEvent(context, ref, EventsCompanion(summary: Value(title)));
  }

  Future<void> _editLocation(
    BuildContext context,
    WidgetRef ref,
    String? current,
  ) async {
    final l = R9EditorStrings.of(context);
    final value = await _textInputDialog(
      context,
      title: l.location,
      initial: current ?? '',
      hint: l.location,
    );
    if (!context.mounted || value == null) return;
    final location = value.trim();
    await _writeEvent(
      context,
      ref,
      EventsCompanion(location: Value(location.isEmpty ? null : location)),
    );
  }

  Future<void> _editNotes(
    BuildContext context,
    WidgetRef ref,
    String? current,
  ) async {
    final l = R9EditorStrings.of(context);
    final value = await _textInputDialog(
      context,
      title: l.editNotes,
      initial: current ?? '',
      hint: l.notesHint,
      multiline: true,
    );
    if (!context.mounted || value == null) return;
    final notes = value.trim();
    await _writeEvent(
      context,
      ref,
      EventsCompanion(description: Value(notes.isEmpty ? null : notes)),
    );
  }

  Future<void> _pickCalendar(BuildContext context, WidgetRef ref) async {
    final picked = await showR9CalendarPicker(
      context,
      ref,
      selected: event.calendarId,
    );
    if (!context.mounted || picked == null || picked == event.calendarId) {
      return;
    }
    await _writeEvent(context, ref, EventsCompanion(calendarId: Value(picked)));
  }

  Future<void> _editTags(
    BuildContext context,
    WidgetRef ref,
    List<Tag> current,
  ) async {
    final initial = current.map((tag) => tag.id).toSet();
    final picked = await showR9TagEditor(context, ref, initial: initial);
    if (!context.mounted || picked == null) return;
    try {
      for (final id in initial.difference(picked)) {
        await ref.read(removeTagFromEventProvider)(
          eventId: event.drifId,
          tagId: id,
        );
      }
      for (final id in picked.difference(initial)) {
        await ref.read(addTagToEventProvider)(eventId: event.drifId, tagId: id);
      }
    } catch (error) {
      debugPrint('r9 event detail: tags failed: $error');
      if (context.mounted) {
        final l = R9EditorStrings.of(context);
        _showSnack(context, _detailBusinessError(l, error, l.actionFailed));
      }
    }
  }

  Future<void> _removeTag(BuildContext context, WidgetRef ref, Tag tag) =>
      _runGuarded(() async {
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l = R9EditorStrings.of(context);
        final addTag = container.read(addTagToEventProvider);
        final removeTag = container.read(removeTagFromEventProvider);
        final eventId = event.drifId;
        final tagId = tag.id;
        try {
          await removeTag(eventId: eventId, tagId: tagId);
          _showUndoSnack(
            messenger,
            l.tagRemoved,
            l.undo,
            () => addTag(eventId: eventId, tagId: tagId),
            errorMessage: l.actionFailed,
          );
        } catch (error) {
          debugPrint('r9 detail: remove event tag failed: $error');
          _showSnackOn(messenger, l.actionFailed);
        }
      });

  Future<void> _removeAttachment(
    BuildContext context,
    WidgetRef ref,
    Attachment attachment,
  ) => _runGuarded(() async {
    final l = R9EditorStrings.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(deleteAttachmentProvider)(attachment.id);
      _showSnackOn(messenger, l.attachmentRemoved);
    } catch (error) {
      debugPrint('r9 detail: remove event attachment failed: $error');
      _showSnackOn(messenger, l.actionFailed);
    }
  });

  Future<void> _deleteOccurrence(
    BuildContext context,
    WidgetRef ref,
    DateTime start,
  ) => _runGuarded(() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = R9EditorStrings.of(context);
    final include = container.read(includeEventOccurrenceProvider);
    final exclude = container.read(excludeEventOccurrenceProvider);
    final workspace = container.read(r9WorkspaceProvider.notifier);
    final eventId = event.drifId;
    try {
      await exclude(id: eventId, occurrenceStart: start);
      workspace.closeDetail();
      _showUndoSnack(
        messenger,
        l.occurrenceDeleted(l.monthDay(start)),
        l.undo,
        () => include(id: eventId, occurrenceStart: start),
        errorMessage: l.actionFailed,
      );
    } catch (error) {
      debugPrint('r9 detail: delete event occurrence failed: $error');
      _showSnackOn(messenger, l.deleteFailed);
    }
  });

  Future<void> _deleteSeries(BuildContext context, WidgetRef ref) =>
      _runGuarded(() async {
        final container = ProviderScope.containerOf(context, listen: false);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final l = R9EditorStrings.of(context);
        final recurring = event.rrule != null && event.rrule!.isNotEmpty;
        final restore = container.read(restoreEventProvider);
        final delete = container.read(deleteEventProvider);
        final workspace = container.read(r9WorkspaceProvider.notifier);
        final eventId = event.drifId;
        final title = event.title;
        try {
          await delete(eventId);
          workspace.closeDetail();
          _showUndoSnack(
            messenger,
            recurring ? l.seriesDeleted : l.movedToTrashNamed(title),
            l.undo,
            () => restore(eventId),
            errorMessage: l.actionFailed,
          );
        } catch (error) {
          debugPrint('r9 detail: delete event failed: $error');
          _showSnackOn(messenger, l.deleteFailed);
        }
      });
}

// ── Shared detail pieces ─────────────────────────────────────────────────

String _detailBusinessError(R9EditorStrings l, Object error, String fallback) {
  if (error is ArgumentError) {
    final msg = '${error.message ?? error}';
    if (msg.contains("subtask must stay in its parent's space")) {
      return l.spaceLockedSubtask;
    }
    if (msg.contains("space must match its children's space")) {
      return l.spaceLockedHasSubtasks;
    }
    if (msg.contains('startDate cannot be after dueDate')) {
      return l.startAfterDue;
    }
  } else if (error is StateError) {
    final msg = error.message;
    if (msg.contains('Recurring Todo completion requires')) {
      return l.recurringCompleteNeedsOccurrence;
    }
    if (msg.startsWith('The new rule cannot represent')) {
      return l.seriesHistoryConflict;
    }
    if (msg.startsWith('A completed occurrence is history')) {
      return l.scopeCompletedLocked;
    }
    if (msg.startsWith('Recurring Todo fields must be updated')) {
      return l.recurringFieldsNeedEditor;
    }
  }
  return fallback;
}

class _DetailField extends StatelessWidget {
  const _DetailField({
    required this.label,
    required this.value,
    this.icon,
    this.onTap,
    this.valueColor,
    this.mutedValue = false,
    this.valueTag,
    this.valueTagColor,
    this.locked = false,
  });

  final String label;
  final String value;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color? valueColor;
  final bool mutedValue;
  final String? valueTag;
  final Color? valueTagColor;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return R9Field(
      label: label,
      value: value,
      icon: icon,
      onTap: onTap,
      valueColor: locked ? ds.faint : valueColor,
      mutedValue: locked || mutedValue,
      valueTag: valueTag,
      valueTagColor: valueTagColor,
      // `.m-scroll>.dp-body .field{min-height:52px}`.
      minHeight: MediaQuery.sizeOf(context).width < R9Size.desktopBreakpoint
          ? 52
          : 48,
      trailing: locked
          ? Icon(Icons.lock_outline, size: 13, color: ds.faint)
          : onTap == null
          ? null
          : Icon(Icons.chevron_right, size: 14, color: ds.faint),
    );
  }
}

/// `base.css .scopeline`: `display:flex; align-items:center; gap:8px;
/// margin:4px 0 10px; font-size:11.5px; color:var(--muted)` — the series
/// repeat rule under 时间, led by the same quiet `.badge.series` pill the head
/// uses, not by a chip row under the title.
class _ScopeLine extends StatelessWidget {
  const _ScopeLine({required this.badge, this.text});

  final String badge;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Container(
            height: 17,
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              border: Border.all(color: ds.line),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(R9Icons.repeat, size: 10, color: ds.faint),
                const SizedBox(width: 3),
                Text(
                  badge,
                  style: R9Type.micro.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: ds.faint,
                  ),
                ),
              ],
            ),
          ),
          if (text != null)
            Text(
              text!,
              style: R9Type.meta.copyWith(fontSize: 11.5, color: ds.muted),
            ),
        ],
      ),
    );
  }
}

/// Compact execution-lease block shown below the autonomy area when an
/// external Agent holds a claim. The user can force-release the lease even if
/// the Agent's token is lost.
class _ClaimLeaseBlock extends StatelessWidget {
  const _ClaimLeaseBlock({
    required this.todo,
    required this.now,
    required this.busy,
    required this.onForceRelease,
  });

  final Todo todo;
  final DateTime now;
  final bool busy;
  final VoidCallback onForceRelease;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final expiresAt = todo.claimExpiresAt;
    final expired = expiresAt == null || !expiresAt.isAfter(now);
    final tone = expired ? ds.warn : ds.primary;
    final actor = <String>[
      todo.claimedByAgent ?? '',
      if (todo.claimedByModel != null && todo.claimedByModel!.isNotEmpty)
        todo.claimedByModel!,
    ].join(' · ');
    final started = todo.claimedAt == null
        ? r9s.none
        : '${r9MdShort(todo.claimedAt!)} ${r9Clock(todo.claimedAt!)}';
    final remaining = expired
        ? r9s.claimExpired
        : r9s.claimRemaining(r9ClaimRemainingClock(expiresAt, now));
    final detail = '$actor · ${r9s.start} $started · $remaining';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.08),
        border: Border.all(color: tone.withValues(alpha: 0.28)),
        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      ),
      child: Row(
        children: [
          Icon(
            expired ? Icons.timer_off_outlined : Icons.sync_rounded,
            size: 12,
            color: tone,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${r9s.activeClaim} · ${expired ? r9s.claimExpired : r9s.claimInProgress}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: tone,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(fontSize: 10, color: ds.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          R9Button(
            label: r9s.forceReleaseClaim,
            small: true,
            variant: R9ButtonVariant.danger,
            onPressed: busy ? null : onForceRelease,
          ),
        ],
      ),
    );
  }
}

/// detail.js `.dp-note`: a pinned strip between the scrolling body and the
/// footer. `flex:none; padding:9px 16px; border-top:1px solid var(--border);
/// font-size:11.5px; line-height:1.5`; the series variant uses the warm
/// `--warn-soft` / `--warn` pair, the occurrence variant `.info` uses
/// `--surf2` / `--muted`. The optional `linkbtn` switches scope.
enum _DetailNoteTone { warn, info }

class _DetailNoteBar extends StatelessWidget {
  const _DetailNoteBar({
    required this.text,
    this.tone = _DetailNoteTone.info,
    this.action,
    this.onAction,
    this.actionEnabled = true,
  });

  final String text;
  final _DetailNoteTone tone;
  final String? action;
  final VoidCallback? onAction;
  final bool actionEnabled;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final warn = tone == _DetailNoteTone.warn;
    final color = warn ? ds.warn : ds.muted;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(
        color: warn ? ds.warnSoft : ds.surface2,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Icon(R9Icons.repeat, size: 11, color: color),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: text),
                  if (action != null && onAction != null)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.baseline,
                      baseline: TextBaseline.alphabetic,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: InkWell(
                          onTap: actionEnabled ? onAction : null,
                          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              action!,
                              style: R9Type.meta.copyWith(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: actionEnabled ? ds.primary : ds.faint,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              style: R9Type.meta.copyWith(
                fontSize: 11.5,
                color: color,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(text, style: R9Type.meta.copyWith(color: context.r9.faint)),
  );
}

class _NotesBox extends StatelessWidget {
  const _NotesBox({
    required this.notes,
    required this.placeholder,
    required this.enabled,
    required this.onTap,
    this.onLockedTap,
  });

  final String? notes;
  final String placeholder;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onLockedTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final body = notes?.trim() ?? '';
    // base.css `.notes`: a bordered, min-height 64px writing surface with the
    // placeholder inside it — not a bare line of text that only reads as empty.
    return InkWell(
      onTap: enabled ? onTap : onLockedTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 64),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: enabled ? ds.surface : ds.surface2,
          border: Border.all(color: ds.lineSoft),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                body.isEmpty ? placeholder : body,
                style: R9Type.body.copyWith(
                  fontSize: 12.5,
                  height: 1.65,
                  color: !enabled || body.isEmpty ? ds.faint : ds.ink2,
                ),
              ),
            ),
            if (!enabled) ...[
              const SizedBox(width: 6),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Icon(Icons.lock_outline, size: 13, color: ds.faint),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// detail.js `.tagrow`: a bare wrap of chips, with no head of its own — the
/// 标签 `.section-h` (label + 编辑 text action) is drawn by the body above it.
/// On the phone `.m-scroll .chip` lifts the chips to 32px.
class _TagsRow extends StatelessWidget {
  const _TagsRow({
    required this.tags,
    required this.l,
    required this.mobile,
    this.onRemove,
  });

  final List<Tag> tags;
  final R9EditorStrings l;
  final bool mobile;

  /// Null on a series occurrence: the chip still renders, but its `×` is
  /// disabled — tags belong to the whole series (`detail.js scopeThis`).
  final ValueChanged<Tag>? onRemove;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: _EmptyHint(l.noTags),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Wrap(
        spacing: 5,
        runSpacing: 5,
        children: [
          for (final tag in tags)
            if (isAgentTagName(tag.name))
              R9Chip(
                label: tag.name,
                large: mobile,
                leading: Icon(
                  Icons.smart_toy_outlined,
                  size: 12,
                  color: r9AgentColor(context),
                ),
                onRemove: onRemove == null ? null : () => onRemove!(tag),
              )
            else
              R9Chip(
                label: tag.name,
                large: mobile,
                leading: R9Dot(color: r9ColorFromHex(tag.color), size: 6),
                onRemove: onRemove == null ? null : () => onRemove!(tag),
              ),
        ],
      ),
    );
  }
}

class _AttachmentSection extends StatelessWidget {
  const _AttachmentSection({
    required this.attachments,
    required this.l,
    required this.onOpen,
    this.onRemove,
  });

  final List<Attachment> attachments;
  final R9EditorStrings l;
  final ValueChanged<Attachment> onOpen;

  /// Null on a series occurrence: attachments belong to the whole series, so
  /// the row keeps 打开 but loses its trash button (`detail.js readOnlyThis`).
  final ValueChanged<Attachment>? onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return _EmptyHint(l.noAttachments);
    final ds = context.r9;
    final mobile = MediaQuery.sizeOf(context).width < R9Size.desktopBreakpoint;
    // `.att` pads 9px vertically; `.m-scroll .att` lifts that to 12 and the
    // icon buttons to 40px.
    final actionSize = R9Size.touchTarget;
    return Column(
      children: [
        for (final attachment in attachments)
          Container(
            constraints: BoxConstraints(minHeight: mobile ? 56 : 50),
            padding: EdgeInsets.symmetric(vertical: mobile ? 12 : 9),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: ds.lineSoft)),
            ),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: ds.surface3,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                  ),
                  child: Icon(
                    Icons.insert_drive_file_outlined,
                    size: 14,
                    color: ds.muted,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        attachment.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: R9Type.body.copyWith(color: ds.ink2),
                      ),
                      Text(
                        [
                          if (attachment.fileSize > 0)
                            l.fileSize(attachment.fileSize),
                          attachment.serverFileRef != null
                              ? l.attachmentSynced
                              : l.attachmentLocalOnly,
                        ].join(' · '),
                        style: R9Type.micro.copyWith(color: ds.muted),
                      ),
                    ],
                  ),
                ),
                R9IconButton(
                  icon: Icons.open_in_new,
                  iconSize: 15,
                  size: actionSize,
                  tooltip: l.openAttachment,
                  onPressed: () => onOpen(attachment),
                ),
                if (onRemove != null)
                  R9IconButton(
                    icon: Icons.delete_outline,
                    iconSize: 15,
                    size: actionSize,
                    tooltip: l.removeAttachment,
                    onPressed: () => onRemove!(attachment),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

// ── Helpers ───────────────────────────────────────────────────────────────

String _calendarName(Map<int, Calendar> calendars, int? id, R9EditorStrings l) {
  final calendar = id == null ? null : calendars[id];
  return calendar?.name ?? l.calendar;
}

TaskInstanceState? _stateForOccurrence(
  List<TaskInstanceState> states,
  Todo todo,
  String? occurrenceId,
) {
  if (occurrenceId == null) return null;
  final syncId = todo.syncId;
  for (final state in states) {
    if (state.occurrenceId != occurrenceId) continue;
    if (syncId != null && state.todoSyncId != syncId) continue;
    return state;
  }
  return null;
}

/// Reads the nominal day (and clock, when the id carries one) out of a
/// canonical occurrence id: `v2:DATE:2026-12-06`,
/// `v1:DT:2026-12-06T21:00:00@Asia/Shanghai`, or the legacy
/// `v1:DATE:2026-12-06@Asia/Shanghai`. Returns null for anything malformed so
/// callers fall back to the series values instead of printing a raw id.
DateTime? _occurrenceDateFromId(String occurrenceId) {
  final match = RegExp(
    r'^v[12]:(?:DATE:|DT:)(\d{4}-\d{2}-\d{2})(?:T(\d{2}):(\d{2}):(\d{2}))?',
  ).firstMatch(occurrenceId);
  if (match == null) return null;
  final day = DateTime.tryParse(match.group(1)!);
  if (day == null) return null;
  final hour = int.tryParse(match.group(2) ?? '') ?? 0;
  final minute = int.tryParse(match.group(3) ?? '') ?? 0;
  return DateTime(day.year, day.month, day.day, hour, minute);
}

DateTime? _occurrenceDate(ProjectedTaskInstance item) {
  final nominal = item.occurrence.nominalAnchor;
  if (nominal is LocalDate) {
    return DateTime(nominal.year, nominal.month, nominal.day);
  }
  if (nominal is LocalDateTime) {
    return DateTime(
      nominal.year,
      nominal.month,
      nominal.day,
      nominal.hour,
      nominal.minute,
    );
  }
  return item.occurrence.resolvedStartInstant?.toLocal();
}

bool _isOverdue(
  DateTime? due,
  bool hasTime,
  DateTime today,
  bool done,
  bool cancelled,
) {
  if (due == null || done || cancelled) return false;
  if (r9SameDay(due, today)) {
    if (!hasTime) return false;
    return due.isBefore(DateTime.now());
  }
  return r9Day(due).isBefore(r9Day(today));
}

/// detail.js reminder field: always `N 条 · 今天 16:45` — the count, then the
/// absolute first trigger rendered relatively to today.
String _reminderLine(
  R9EditorStrings l,
  List<Reminder> reminders,
  DateTime today,
) {
  if (reminders.isEmpty) return l.noReminders;
  final sorted = [...reminders]
    ..sort((a, b) => a.triggerTime.compareTo(b.triggerTime));
  final first = sorted.first.triggerTime;
  return '${l.detailReminderCount(sorted.length)} · '
      '${l.reminderAt(l.relative(first, today), l.clock(first))}';
}

void _showSnack(BuildContext context, String message) {
  _showSnackOn(ScaffoldMessenger.maybeOf(context), message);
}

void _showSnackOn(ScaffoldMessengerState? messenger, String message) {
  if (messenger == null || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showR9SnackBar(SnackBar(content: Text(message)));
}

void _showUndoSnack(
  ScaffoldMessengerState? messenger,
  String message,
  String undoLabel,
  FutureOr<void> Function() onUndo, {
  required String errorMessage,
}) {
  if (messenger == null || !messenger.mounted) return;
  messenger
    ..hideCurrentSnackBar()
    ..showR9SnackBar(
      SnackBar(
        content: Text(message),
        action: SnackBarAction(
          label: undoLabel,
          onPressed: () {
            unawaited(() async {
              try {
                await onUndo();
              } catch (error) {
                debugPrint('r9 detail: undo failed: $error');
                _showSnackOn(messenger, errorMessage);
              }
            }());
          },
        ),
      ),
    );
}

String _normalizedSubtaskSpace(Todo parent) {
  final raw = parent.spaceId?.trim();
  return (raw == null || raw.isEmpty) ? personalSpaceSlug : raw;
}

Future<void> _addSubtask(
  BuildContext context,
  WidgetRef ref,
  Todo parent,
) async {
  final l = R9EditorStrings.of(context);
  final title = await showDialog<String>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (context) => _SubtaskDialog(l: l),
  );
  final trimmed = title?.trim() ?? '';
  if (trimmed.isEmpty) return;
  try {
    await ref.read(createTodoProvider)(
      calendarId: parent.calendarId,
      summary: trimmed,
      priority: 0,
      status: 'NEEDS-ACTION',
      parentId: parent.id,
      spaceId: _normalizedSubtaskSpace(parent),
    );
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showR9SnackBar(SnackBar(content: Text(l.subtaskAdded(trimmed))));
    }
  } catch (error) {
    debugPrint('r9 detail: create subtask failed: $error');
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showR9SnackBar(SnackBar(content: Text(l.saveFailed)));
    }
  }
}

Future<void> _carryOverSubtasks(
  BuildContext context,
  WidgetRef ref,
  Todo parent,
  DateTime today,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l = R9EditorStrings.of(context);
  final day = await showDialog<DateTime>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (context) => _CarryOverDialog(l: l, today: today),
  );
  if (day == null || !context.mounted) return;
  final carryOver = container.read(carryOverSubtasksProvider);
  final workspace = container.read(r9WorkspaceProvider.notifier);
  try {
    final result = await carryOver(parentId: parent.id, targetDate: day);
    if (!result.didCarry) {
      _showSnackOn(messenger, l.carryOverNoUnfinished);
      return;
    }
    final newParentId = result.newParentId!;
    if (messenger == null || !messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showR9SnackBar(
        SnackBar(
          content: Text(
            l.carryOverDone(result.movedIds.length, l.monthDay(day)),
          ),
          action: SnackBarAction(
            label: r9s.viewAction,
            onPressed: () => workspace.openTodo(newParentId),
          ),
        ),
      );
  } catch (error) {
    debugPrint('r9 detail: carry over subtasks failed: $error');
    _showSnackOn(messenger, l.saveFailed);
  }
}

class _CarryOverDialog extends StatefulWidget {
  const _CarryOverDialog({required this.l, required this.today});

  final R9EditorStrings l;
  final DateTime today;

  @override
  State<_CarryOverDialog> createState() => _CarryOverDialogState();
}

class _CarryOverDialogState extends State<_CarryOverDialog> {
  late DateTime _day = r9AddDays(widget.today, 1);

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: r9Day(widget.today),
      lastDate: r9AddDays(widget.today, 730),
      locale: Localizations.localeOf(context),
    );
    if (picked == null) return;
    setState(() => _day = r9Day(picked));
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.l;
    return AlertDialog(
      title: Text(l.carryOverTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.carryOverNote),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              R9Chip(
                label: l.tomorrow,
                selected: _day == r9AddDays(widget.today, 1),
                onTap: () => setState(() => _day = r9AddDays(widget.today, 1)),
              ),
              R9Chip(
                label: l.monthDay(_day),
                icon: Icons.event_outlined,
                selected: true,
                onTap: _pickDate,
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_day),
          child: Text(l.carryOverSubtasks),
        ),
      ],
    );
  }
}

Future<void> _removeSubtask(BuildContext context, Todo subtask) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final l = R9EditorStrings.of(context);
  final delete = container.read(deleteTodoProvider);
  final restore = container.read(restoreTodoProvider);
  final subtaskId = subtask.id;
  final summary = subtask.summary;
  try {
    await delete(subtaskId);
    _showUndoSnack(
      messenger,
      l.subtaskRemoved(summary),
      l.undo,
      () => restore(subtaskId),
      errorMessage: l.actionFailed,
    );
  } catch (error) {
    debugPrint('r9 detail: delete subtask failed: $error');
    _showSnackOn(messenger, l.saveFailed);
  }
}

/// The parent's subtasks, drawn as real to-do rows: complete, open, delete.
class _PlansSection extends StatelessWidget {
  const _PlansSection({
    required this.plans,
    required this.l,
    required this.onEdit,
    required this.onCancel,
    this.busy = false,
    this.busyPlanIds = const <int>{},
    this.emptyHint,
  });

  final List<TaskAllocation> plans;
  final R9EditorStrings l;
  final ValueChanged<TaskAllocation> onEdit;
  final ValueChanged<TaskAllocation> onCancel;
  final bool busy;
  final Set<int> busyPlanIds;

  /// detail.js gives an occurrence with no block of its own its own copy.
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    if (plans.isEmpty) return _EmptyHint(emptyHint ?? l.noPlans);
    final ds = context.r9;
    final ordered = [...plans]..sort((a, b) => a.startAt.compareTo(b.startAt));
    // `.m-scroll .alloc-row` lifts the row to 52px on the phone.
    final mobile = MediaQuery.sizeOf(context).width < R9Size.desktopBreakpoint;
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Column(
        children: [
          for (final plan in ordered)
            Builder(
              builder: (context) {
                final planBusy = busy || busyPlanIds.contains(plan.id);
                final start = plan.startAt.toLocal();
                final end = plan.endAt.toLocal();
                final crossesDay = !r9SameDay(start, end);
                // detail.js `.alloc-row`: a two-line block — the date in 12px
                // semibold above the clock range in 10.5px muted — with the
                // duration and a cancel at the right edge. `.alloc-list` opens
                // with a hairline above the first row; `.m-scroll` lifts the
                // row to 52px on the phone.
                return Container(
                  constraints: BoxConstraints(minHeight: mobile ? 52 : 44),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: ds.lineSoft)),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(width: 2),
                      Expanded(
                        child: InkWell(
                          onTap: planBusy ? null : () => onEdit(plan),
                          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  l.monthDay(start),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: R9Type.button.copyWith(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: ds.ink,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  '${l.clock(start)}–${l.clock(end)}'
                                  '${crossesDay ? ' · ${l.monthDayShort(end)}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: R9Type.micro.copyWith(
                                    fontSize: 10.5,
                                    color: ds.muted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        r9DurationText(start, end),
                        style: R9Type.micro.copyWith(
                          fontSize: 10.5,
                          color: ds.muted,
                        ),
                      ),
                      R9IconButton(
                        icon: Icons.close,
                        iconSize: 14,
                        tooltip: l.cancelPlan,
                        onPressed: planBusy ? null : () => onCancel(plan),
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _SubtasksSection extends ConsumerStatefulWidget {
  const _SubtasksSection({
    required this.parent,
    required this.l,
    required this.calendars,
  });

  final Todo parent;
  final R9EditorStrings l;
  final Map<int, Calendar> calendars;

  @override
  ConsumerState<_SubtasksSection> createState() => _SubtasksSectionState();
}

class _SubtasksSectionState extends ConsumerState<_SubtasksSection> {
  final Set<int> _busyIds = <int>{};

  Todo get parent => widget.parent;
  R9EditorStrings get l => widget.l;
  Map<int, Calendar> get calendars => widget.calendars;

  Future<void> _toggleSubtask(BuildContext context, Todo subtask) async {
    if (_busyIds.contains(subtask.id)) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final toggle = container.read(toggleTodoProvider);
    final subtaskId = subtask.id;
    final summary = subtask.summary;
    final oldDone = r9TodoDone(subtask);
    setState(() => _busyIds.add(subtaskId));
    try {
      await toggle(id: subtaskId, isCompleted: !oldDone);
      _showUndoSnack(
        messenger,
        oldDone ? r9s.markedIncomplete(summary) : l.subtaskCompleted(summary),
        l.undo,
        () => toggle(id: subtaskId, isCompleted: oldDone, undo: true),
        errorMessage: l.completionFailed,
      );
    } catch (error) {
      debugPrint('r9 detail: toggle subtask failed: $error');
      _showSnackOn(messenger, l.completionFailed);
    } finally {
      if (mounted) setState(() => _busyIds.remove(subtaskId));
    }
  }

  Future<void> _deleteSubtask(BuildContext context, Todo subtask) async {
    if (_busyIds.contains(subtask.id)) return;
    setState(() => _busyIds.add(subtask.id));
    try {
      await _removeSubtask(context, subtask);
    } finally {
      if (mounted) setState(() => _busyIds.remove(subtask.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final subtasks =
        ref.watch(subtasksProvider(parent.id)).valueOrNull ?? const <Todo>[];
    if (subtasks.isEmpty) return _EmptyHint(l.noSubtasks);
    // Shared hierarchy index: no per-row `watchSubtasks()` subscriptions.
    final hierarchy = ref.watch(todoHierarchyProvider).valueOrNull;
    // `.sub-row{min-height:42px}` on desktop; `.m-scroll .sub-row` lifts the
    // phone row to 48px. `.sub-row` rows carry a bottom hairline.
    final mobile = MediaQuery.sizeOf(context).width < R9Size.desktopBreakpoint;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final subtask in subtasks)
          Semantics(
            identifier: 'r9-todo-row-${subtask.id}',
            child: Container(
              constraints: BoxConstraints(minHeight: mobile ? 48 : 42),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: ds.lineSoft)),
              ),
              child: Row(
                children: [
                  R9Check(
                    done: r9TodoDone(subtask),
                    semanticLabel: l.subtaskCheck(subtask.summary),
                    onTap: _busyIds.contains(subtask.id)
                        ? null
                        : () => _toggleSubtask(context, subtask),
                  ),
                  // R13-4 P2-5: the title keeps two lines and the trailing × stays
                  // fixed at the row end; the inherited-calendar meta moves under
                  // the title instead of competing for the same horizontal space.
                  Expanded(
                    child: InkWell(
                      onTap: () => ref
                          .read(r9WorkspaceProvider.notifier)
                          .openTodo(subtask.id),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              subtask.summary,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: R9Type.body.copyWith(
                                fontSize: 12.5,
                                color: r9TodoDone(subtask) ? ds.faint : ds.ink,
                                decoration: r9TodoDone(subtask)
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _subtaskMeta(subtask),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: R9Type.micro.copyWith(
                                fontSize: 10.5,
                                color: ds.faint,
                              ),
                            ),
                            if (hierarchy != null &&
                                hierarchy.statsFor(subtask.id).hasChildren) ...[
                              const SizedBox(height: 2),
                              R9DescendantBadge(
                                stats: hierarchy.statsFor(subtask.id),
                                compact: mobile,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  R9IconButton(
                    icon: Icons.close,
                    iconSize: 14,
                    tooltip: l.removeSubtask,
                    onPressed: _busyIds.contains(subtask.id)
                        ? null
                        : () => _deleteSubtask(context, subtask),
                  ),
                ],
              ),
            ),
          ),
        // detail.js `.ok-note` after the list: what a subtask does and does not
        // inherit from its parent.
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            l.subtaskInheritNote,
            style: R9Type.meta.copyWith(
              fontSize: 11,
              height: 1.6,
              color: ds.muted,
            ),
          ),
        ),
      ],
    );
  }

  String _subtaskMeta(Todo subtask) {
    final calendar = _calendarName(calendars, subtask.calendarId, l);
    final rule = subtask.recurrenceRule ?? subtask.rrule;
    if (rule != null && rule.isNotEmpty) {
      return l.subtaskMetaRepeating(r9RepeatLabel(rule), calendar);
    }
    return l.subtaskMeta(calendar);
  }
}

class _SubtaskDialog extends StatefulWidget {
  const _SubtaskDialog({required this.l});

  final R9EditorStrings l;

  @override
  State<_SubtaskDialog> createState() => _SubtaskDialogState();
}

class _SubtaskDialogState extends State<_SubtaskDialog> {
  final _controller = TextEditingController();
  bool _empty = true;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final empty = _controller.text.trim().isEmpty;
      if (empty != _empty) setState(() => _empty = empty);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    if (_empty) return;
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.l.addSubtask),
      content: TextField(
        controller: _controller,
        autofocus: true,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: widget.l.subtaskHint,
          errorText: _empty ? widget.l.subtaskEmptyTitle : null,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.l.cancel),
        ),
        TextButton(
          onPressed: _empty ? null : _submit,
          child: Text(widget.l.add),
        ),
      ],
    );
  }
}

Future<String?> _textInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  bool multiline = false,
}) {
  final l = R9EditorStrings.of(context);
  return showDialog<String>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (context) => _TextInputDialog(
      title: title,
      initial: initial,
      hint: hint,
      multiline: multiline,
      cancelLabel: l.cancel,
      saveLabel: l.save,
    ),
  );
}

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.multiline,
    required this.cancelLabel,
    required this.saveLabel,
  });

  final String title;
  final String initial;
  final String? hint;
  final bool multiline;
  final String cancelLabel;
  final String saveLabel;

  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.of(context).pop(_controller.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        minLines: widget.multiline ? 3 : 1,
        maxLines: widget.multiline ? 8 : 1,
        textInputAction: widget.multiline
            ? TextInputAction.newline
            : TextInputAction.done,
        onSubmitted: widget.multiline ? null : (_) => _submit(),
        decoration: InputDecoration(hintText: widget.hint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(widget.cancelLabel),
        ),
        TextButton(onPressed: _submit, child: Text(widget.saveLabel)),
      ],
    );
  }
}
