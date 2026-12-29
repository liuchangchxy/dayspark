import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/action_projection_provider.dart';
import '../../../domain/providers/calendar_view_provider.dart';
import '../../../domain/providers/task_allocations_provider.dart';
import '../../../domain/providers/todo_batch_provider.dart';
import '../../../domain/providers/todo_pin.dart';
import '../../../domain/providers/todo_pin_provider.dart';
import '../../../domain/providers/spaces_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/providers/todos_ui_prefs_provider.dart';
import '../../../domain/records/todo_hierarchy.dart';
import '../../../domain/records/todo_occurrence.dart';
import '../../../domain/records/writers/todo_batch_writer.dart';
import '../../../l10n/r9_calendar_strings.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../../../l10n/r9_strings.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import '../ai_entry.dart';
import '../composer_draft.dart';
import '../data.dart';
import '../feedback.dart';
import '../format.dart';
import '../primitives.dart';
import '../recent_done.dart';
import '../state.dart';
import '../tokens.dart';
import '../widgets.dart';
import 'editors.dart';
import 'planning_panel.dart';
import 'pickers/date_pickers.dart';
import 'sheets.dart';

class TodoPage extends ConsumerStatefulWidget {
  const TodoPage({super.key});

  @override
  ConsumerState<TodoPage> createState() => _TodoPageState();
}

class _TodoPageState extends ConsumerState<TodoPage> {
  /// R12 #4: long-press / header-button multi-selection over this page.
  bool _selectionMode = false;
  bool _batchBusy = false;
  final Set<int> _selected = <int>{};

  /// The selectable todo ids in the current mode/list; virtual recurring
  /// instance rows are deliberately absent.
  Set<int> _selectableIds = const <int>{};
  int _lockedInstanceCount = 0;

  bool get _allSelected =>
      _selectableIds.isNotEmpty && _selectableIds.every(_selected.contains);

  void _enterSelection([int? initialId]) {
    setState(() {
      _selectionMode = true;
      _selected.clear();
      if (initialId != null && _selectableIds.contains(initialId)) {
        _selected.add(initialId);
      }
    });
  }

  void _exitSelection() {
    if (!_selectionMode && _selected.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selected.clear();
    });
  }

  void _toggleSelected(int id) {
    if (!_selectableIds.contains(id)) return;
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(_selectableIds);
      }
    });
  }

  bool _rowSelectable(Todo todo, String? occurrenceId, {bool done = false}) {
    if (done || r9TodoDone(todo) || r9TodoCancelled(todo)) return false;
    return occurrenceId == null;
  }

  /// Records one rendered row for the current build: a virtual recurring
  /// instance row is never selectable (it has no single stored row to batch
  /// write), so it only feeds the "instances can't be selected" hint.
  bool _noteRow(Todo todo, String? occurrenceId, {bool done = false}) {
    if (occurrenceId != null && !done) _lockedInstanceCount++;
    final selectable = _rowSelectable(todo, occurrenceId, done: done);
    if (selectable) _selectableIds.add(todo.id);
    return selectable;
  }

  String _skipDetails(TodoBatchResult result) {
    final recurring = result.skippedFor(TodoBatchSkipReason.recurringSeries);
    final invalidDate = result.skippedFor(TodoBatchSkipReason.startAfterDue);
    final other = result.skippedCount - recurring - invalidDate;
    final parts = <String>[
      if (recurring > 0) r9s.batchSkippedRecurring(recurring),
      if (invalidDate > 0) r9s.batchSkippedInvalidDate(invalidDate),
      if (other > 0) r9s.batchSkippedOther(other),
    ];
    return r9s.batchSkippedSummary(parts);
  }

  /// One batch action produces exactly one snackbar: the summary, the optional
  /// skipped count and the single Undo action all live in that one message.
  void _showBatchFeedback(
    ScaffoldMessengerState? messenger,
    ProviderContainer container,
    TodoBatchResult result, {
    required String successMessage,
  }) {
    if (result.changedCount == 0) {
      final message = result.skippedCount > 0
          ? _skipDetails(result)
          : r9s.batchNothingChanged;
      messenger?.showR9SnackBar(SnackBar(content: Text(message)));
      return;
    }
    final message = result.skippedCount > 0
        ? r9s.batchResultWithSkips(successMessage, _skipDetails(result))
        : successMessage;
    final undo = result.undo;
    messenger?.showR9SnackBar(
      SnackBar(
        content: Text(message),
        action: undo == null
            ? null
            : SnackBarAction(
                label: r9s.undo,
                onPressed: () async {
                  try {
                    await container.read(undoTodoBatchProvider)(undo);
                  } catch (error) {
                    debugPrint('r9 todo batch: undo failed: $error');
                    messenger.showR9SnackBar(
                      SnackBar(content: Text(r9s.batchFailed)),
                    );
                  }
                },
              ),
      ),
    );
  }

  Future<void> _runBatch(
    BuildContext context,
    Future<TodoBatchResult> Function(ProviderContainer container) run, {
    required String Function(TodoBatchResult result) successMessage,
  }) async {
    if (_batchBusy) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final editorStrings = R9EditorStrings.of(context);
    final spaceLockedSubtask = editorStrings.spaceLockedSubtask;
    final spaceLockedHasSubtasks = editorStrings.spaceLockedHasSubtasks;
    setState(() => _batchBusy = true);
    try {
      final result = await run(container);
      if (!mounted) return;
      _exitSelection();
      _showBatchFeedback(
        messenger,
        container,
        result,
        successMessage: successMessage(result),
      );
    } catch (error) {
      debugPrint('r9 todo batch: action failed: $error');
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(
            _batchErrorMessage(
              zh: zh,
              spaceLockedSubtask: spaceLockedSubtask,
              spaceLockedHasSubtasks: spaceLockedHasSubtasks,
              error: error,
              fallback: r9s.batchFailed,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  String _batchErrorMessage({
    required bool zh,
    required String spaceLockedSubtask,
    required String spaceLockedHasSubtasks,
    required Object error,
    required String fallback,
  }) {
    if (error is ArgumentError) {
      final msg = '${error.message ?? error}';
      if (msg.contains("subtask must stay in its parent's space")) {
        return spaceLockedSubtask;
      }
      if (msg.contains("space must match its children's space")) {
        return spaceLockedHasSubtasks;
      }
      if (msg.contains('startDate cannot be after dueDate')) {
        return zh
            ? '开始日期不能晚于截止日期。'
            : 'Start cannot be after the due date.';
      }
      if (msg.contains('does not exist')) {
        return zh ? '目标日历已不存在，请重新选择' : 'Target calendar no longer exists.';
      }
    } else if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Recurring Todo completion requires')) {
        return zh
            ? '重复待办需要逐次完成'
            : 'Recurring to-dos must be completed per occurrence.';
      }
      if (msg.startsWith('The new rule cannot represent')) {
        return zh
            ? '新设置无法保留已完成的记录，请选择「整个系列」。'
            : 'The new settings cannot keep completed occurrences; choose “Entire series”.';
      }
      if (msg.startsWith('A completed occurrence is history')) {
        return zh
            ? '这一次已完成，属于历史，不能单独修改。'
            : 'This occurrence is completed; its record is history and cannot be edited alone.';
      }
    }
    return fallback;
  }

  Future<void> _batchComplete(BuildContext context) async {
    if (_batchBusy || _selected.isEmpty) return;
    final ids = _selected.toList();
    await _runBatch(
      context,
      (container) => container.read(batchCompleteTodosProvider)(ids),
      successMessage: (result) => r9s.batchCompleted(result.changedCount),
    );
  }

  Future<void> _batchDelete(BuildContext context) async {
    if (_batchBusy || _selected.isEmpty) return;
    final count = _selected.length;
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      builder: (dialogContext) => AlertDialog(
        title: Text(r9s.batchDeleteTitle(count)),
        content: Text(r9s.batchDeleteBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(r9s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              r9s.batchDeleteConfirm,
              style: TextStyle(color: dialogContext.r9.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final ids = _selected.toList();
    await _runBatch(
      context,
      (container) => container.read(batchDeleteTodosProvider)(ids),
      successMessage: (result) => r9s.batchDeleted(result.changedCount),
    );
  }

  Future<void> _batchSetDue(BuildContext context) async {
    if (_batchBusy || _selected.isEmpty) return;
    final picked = await showR9DuePicker(
      context,
      initial: const R9DueValue.none(),
      base: r9Day(DateTime.now()),
    );
    if (picked == null || !context.mounted) return;
    final ids = _selected.toList();
    await _runBatch(
      context,
      (container) => container.read(batchSetDueTodosProvider)(
        ids,
        dueDate: picked.date,
        dueHasTime: picked.hasTime,
      ),
      successMessage: (result) => r9s.batchDueChanged(result.changedCount),
    );
  }

  Future<void> _batchPin(
    BuildContext context,
    TodoPinPosition? position,
  ) async {
    if (_batchBusy || _selected.isEmpty) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final editorStrings = R9EditorStrings.of(context);
    final spaceLockedSubtask = editorStrings.spaceLockedSubtask;
    final spaceLockedHasSubtasks = editorStrings.spaceLockedHasSubtasks;
    final ids = _selected.toList();
    setState(() => _batchBusy = true);
    try {
      await container.read(setTodosPinProvider)(ids, position);
      if (!mounted) return;
      _exitSelection();
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(
            switch (position) {
              TodoPinPosition.top => r9s.batchPinnedTop(ids.length),
              TodoPinPosition.bottom => r9s.batchPinnedBottom(ids.length),
              null => r9s.batchUnpinned(ids.length),
            },
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 todo batch pin: action failed: $error');
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(
            _batchErrorMessage(
              zh: zh,
              spaceLockedSubtask: spaceLockedSubtask,
              spaceLockedHasSubtasks: spaceLockedHasSubtasks,
              error: error,
              fallback: r9s.pinFailed,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchSetCalendar(BuildContext context) async {
    if (_batchBusy || _selected.isEmpty) return;
    final picked = await showR9CalendarPicker(context, ref, selected: null);
    if (picked == null || !context.mounted) return;
    final ids = _selected.toList();
    await _runBatch(
      context,
      (container) => container.read(batchSetCalendarTodosProvider)(
        ids,
        calendarId: picked,
      ),
      successMessage: (result) => r9s.batchCalendarChanged(result.changedCount),
    );
  }

  @override
  Widget build(BuildContext context) {
    final workspace = ref.watch(r9WorkspaceProvider);
    final today = r9Day(ref.watch(r9ClockProvider));
    final browse = workspace.browseDate;
    final pending = ref.watch(pendingTodosProvider);
    final completed = ref.watch(completedTodosProvider);
    final unplanned = ref.watch(unplannedTodosProvider);
    final calendars = ref.watch(r9CalendarsProvider);
    final tagMap = ref.watch(r9TodoTagMapProvider);
    final instanceStates =
        ref.watch(actionTaskInstanceStatesProvider).valueOrNull ??
        const <TaskInstanceState>[];
    final allocations =
        ref.watch(allActiveTaskAllocationsProvider).valueOrNull ??
        const <TaskAllocationCalendarItem>[];
    final recent = ref.watch(r9RecentDoneProvider);
    final includeSubtasks = workspace.todoMode == R9TodoMode.all &&
        workspace.includeSubtasks;
    // Flat mode reads the single shared hierarchy index; top-level modes keep
    // their existing top-level DAO queries.
    final hierarchyAsync = includeSubtasks
        ? ref.watch(todoHierarchyProvider)
        : AsyncValue<TodoHierarchy>.data(TodoHierarchy.empty);
    final requiredData = [
      pending,
      completed,
      unplanned,
      ref.watch(actionTaskInstanceStatesProvider),
      ref.watch(allActiveTaskAllocationsProvider),
      if (includeSubtasks) hierarchyAsync,
    ];
    final loadError = requiredData.where((value) => value.hasError).firstOrNull;
    // A failed refresh over an already-rendered list is a warning, not an
    // empty database. Only a first load with no value replaces the page.
    final noUsableData = requiredData.every((value) => !value.hasValue);
    if (loadError != null && noUsableData) {
      return Center(
        child: R9EmptyState(
          title: r9s.dataLoadError,
          body: r9s.localDataError(loadError.error!),
          action: R9Button(
            label: r9s.retry,
            onPressed: () {
              ref.invalidate(pendingTodosProvider);
              ref.invalidate(completedTodosProvider);
              ref.invalidate(unplannedTodosProvider);
              ref.invalidate(actionTaskInstanceStatesProvider);
              ref.invalidate(allActiveTaskAllocationsProvider);
              ref.invalidate(allTodosIncludingSubtasksProvider);
            },
          ),
        ),
      );
    }
    if (requiredData.any((value) => value.isLoading && !value.hasValue)) {
      return const Center(child: CircularProgressIndicator());
    }

    final stateMap = {
      for (final state in instanceStates)
        '${state.todoSyncId}:${state.occurrenceId}': state,
    };
    final allocationMap = <int, List<TaskAllocationCalendarItem>>{};
    for (final item in allocations) {
      allocationMap.putIfAbsent(item.todo.id, () => []).add(item);
    }

    final hierarchy = hierarchyAsync.valueOrNull ?? TodoHierarchy.empty;
    // The desktop head and the phone 待安排 door count the same rows the
    // planning sheet lists: unscheduled todos visible under the workspace
    // filters and not hidden from the calendar.
    final unscheduledCount = (unplanned.valueOrNull ?? const [])
        .where((todo) => _passFilter(todo, workspace, tagMap))
        .length;
    final allPending = [
      ...pending.valueOrNull ?? const <Todo>[],
      ...unplanned.valueOrNull ?? const <Todo>[],
    ];
    // Flat mode counts every incomplete depth under the workspace filters;
    // top-level mode keeps the original root-only count and row set.
    final flatFiltered = includeSubtasks
        ? hierarchy.items
            .where((todo) => _passFilter(todo, workspace, tagMap))
            .toList()
        : <Todo>[];
    final active = includeSubtasks
        ? flatFiltered.where(TodoHierarchy.isIncomplete).toList()
        : allPending
            .where((todo) => _passFilter(todo, workspace, tagMap))
            .toList();
    final uniqueActive = {
      for (final todo in active) todo.id: todo,
    }.values.toList();
    final completedFiltered = includeSubtasks
        ? flatFiltered
            .where((todo) => todo.status == 'COMPLETED')
            .toList()
        : (completed.valueOrNull ?? const [])
            .where((todo) => _passFilter(todo, workspace, tagMap))
            .toList();
    final todoById = <int, Todo>{
      if (includeSubtasks) ...{
        for (final todo in hierarchy.items) todo.id: todo,
      } else ...{
        for (final todo in allPending) todo.id: todo,
        for (final todo in completed.valueOrNull ?? const <Todo>[])
          todo.id: todo,
      },
    };
    final todoBySync = <String, Todo>{
      for (final todo in todoById.values)
        if (todo.syncId != null && todo.syncId!.isNotEmpty) todo.syncId!: todo,
    };

    // Selection scope is derived from the rows this build actually renders.
    _selectableIds = <int>{};
    _lockedInstanceCount = 0;
    final hasFilter = _hasActiveFilter(workspace);
    final body = switch (workspace.todoMode) {
      R9TodoMode.unscheduled => _unscheduledList(
        context,
        ref,
        today: today,
        todos: (unplanned.valueOrNull ?? const [])
            .where((todo) => _passFilter(todo, workspace, tagMap))
            .toList(),
        calendars: calendars,
        allocationMap: allocationMap,
        hasFilter: hasFilter,
      ),
      R9TodoMode.all => _allList(
        context,
        ref,
        today: today,
        todos: uniqueActive,
        completed: completedFiltered,
        calendars: calendars,
        workspace: workspace,
        stateMap: stateMap,
        allocationMap: allocationMap,
        recent: recent,
        todoById: todoById,
        hierarchy: hierarchy,
        reorderable: !includeSubtasks,
        hasFilter: hasFilter,
      ),
      R9TodoMode.due => _dueList(
        context,
        ref,
        today: today,
        browse: browse,
        todos: uniqueActive,
        completed: completedFiltered,
        calendars: calendars,
        workspace: workspace,
        stateMap: stateMap,
        allocationMap: allocationMap,
        recent: recent,
        todoById: todoById,
        instanceStates: instanceStates,
        todoBySync: todoBySync,
        hasFilter: hasFilter,
      ),
    };

    // Drop selections that are no longer part of the rendered selectable set
    // (e.g. after a refresh or a mode switch).
    if (_selected.isNotEmpty) {
      _selected.removeWhere((id) => !_selectableIds.contains(id));
    }

    // The prototype gives each mode its own measure: 820 for All and Due, 760
    // for Unscheduled, 860 on narrow desktop, and a phone keeps the full width.
    final maxWidth = !context.r9Desktop
        ? double.infinity
        : context.r9NarrowDesktop
        ? 860.0
        : (workspace.todoMode == R9TodoMode.unscheduled ? 760.0 : 820.0);

    final list = ListView(
      key: PageStorageKey('todo-${workspace.todoMode.name}'),
      padding: EdgeInsets.fromLTRB(
        context.r9Desktop ? 30 : 16,
        0,
        context.r9Desktop ? 30 : 16,
        26,
      ),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // A series with an unreadable rule used to disappear from every list
                // without explanation; name it here and open the series to repair it.
                const R9RecurrenceErrorBanner(),
                if (loadError != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    margin: const EdgeInsets.only(bottom: 6),
                    decoration: BoxDecoration(
                      color: context.r9.warnSoft,
                      borderRadius: BorderRadius.circular(
                        context.r9.r(R9Size.r3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            r9s.localDataError(loadError.error!),
                            style: R9Type.micro.copyWith(
                              fontSize: 11.5,
                              color: context.r9.warn,
                            ),
                          ),
                        ),
                        R9Button(
                          label: r9s.retry,
                          small: true,
                          variant: R9ButtonVariant.ghost,
                          onPressed: () {
                            ref.invalidate(pendingTodosProvider);
                            ref.invalidate(completedTodosProvider);
                            ref.invalidate(unplannedTodosProvider);
                            ref.invalidate(actionTaskInstanceStatesProvider);
                            ref.invalidate(allActiveTaskAllocationsProvider);
                            ref.invalidate(allTodosIncludingSubtasksProvider);
                          },
                        ),
                      ],
                    ),
                  ),
                // Prototype order: head (tabs + count + actions) → rail → filter →
                // list. The rail owns the browse date, so it sits under the tabs.
                if (context.r9Desktop)
                  _head(
                    context,
                    ref,
                    today,
                    workspace,
                    uniqueActive,
                    unscheduledCount: unscheduledCount,
                    openCount: active.length,
                    topLevelOpenCount: uniqueActive.length,
                  ),
                // todo.js `todoDesktop` puts the rail under the head in All and Due;
                // mobile.js keeps it for the Due tab only (`.m-rail`), so a phone's
                // All list starts straight at its groups.
                if (context.r9Desktop
                    ? workspace.todoMode != R9TodoMode.unscheduled
                    : false)
                  _rail(
                    context,
                    ref,
                    today,
                    workspace,
                    calendars,
                    stateMap,
                    todos: uniqueActive,
                  ),
                _spaceFilterBar(context, ref, workspace),
                if (workspace.calendarFilterId != null ||
                    workspace.tagFilterId != null ||
                    workspace.spaceFilter != null ||
                    workspace.autonomyFilter != null)
                  _filterLine(context, ref, workspace, calendars),
                body,
              ],
            ),
          ),
        ),
      ],
    );

    if (!context.r9Desktop) {
      // mobile.js `mobileTodo` order: pinned `.m-top` (待办 · search) → the
      // `.m-filters` tab row → the Due rail → the scrolling list. The band and
      // tabs do not travel with the rows.
      return Column(
        children: [
          if (_selectionMode)
            _selectionBar(context, maxWidth: maxWidth)
          else
            R9MobilePageHeader(
              title: r9s.todo,
              actions: [
                R9IconButton(
                  icon: Icons.checklist,
                  size: R9Size.touchTarget,
                  iconSize: 18,
                  tooltip: r9s.select,
                  onPressed: _selectableIds.isEmpty ? null : _enterSelection,
                ),
                const R9AiEntryButton(),
                R9IconButton(
                  icon: Icons.search,
                  size: R9Size.touchTarget,
                  iconSize: 18,
                  tooltip: r9s.search,
                  onPressed: () {
                    ref.read(r9SearchProvider.notifier).open(R9View.todo);
                    ref
                        .read(r9WorkspaceProvider.notifier)
                        .openOverlay(R9Overlay.search);
                  },
                ),
              ],
            ),
          if (!_selectionMode)
            _mobileFilters(context, ref, workspace, unscheduledCount),
          if (workspace.todoMode == R9TodoMode.due)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: _rail(
                context,
                ref,
                today,
                workspace,
                calendars,
                stateMap,
                todos: uniqueActive,
              ),
            ),
          if (workspace.todoMode == R9TodoMode.all)
            _includeSubtasksToggle(context, ref, workspace),
          Expanded(child: list),
          R9ComposerSlot(
            origin: R9ComposerOrigin.todo,
            fallbackDate: browse.isBefore(today) ? today : browse,
          ),
        ],
      );
    }

    return Column(
      children: [
        if (_selectionMode) _selectionBar(context, maxWidth: maxWidth),
        Expanded(child: list),
        R9ComposerSlot(origin: R9ComposerOrigin.todo, fallbackDate: browse),
      ],
    );
  }

  /// R12 #4 selection action bar: count, select all/none, the four batch
  /// actions and an explicit exit back to the normal completion checks.
  Widget _selectionBar(BuildContext context, {required double maxWidth}) {
    final ds = context.r9;
    final count = _selected.length;
    final hasSelection = count > 0;
    final canAct = hasSelection && !_batchBusy;
    final all = _allSelected;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(
        context.r9Desktop ? 30 : 12,
        8,
        context.r9Desktop ? 30 : 12,
        8,
      ),
      decoration: BoxDecoration(
        color: ds.primary.withValues(alpha: 0.06),
        border: Border(bottom: BorderSide(color: ds.lineSoft)),
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          Row(
            children: [
              R9IconButton(
                icon: Icons.close,
                size: R9Size.touchTarget,
                iconSize: 18,
                tooltip: r9s.exitSelection,
                onPressed: _batchBusy ? null : _exitSelection,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      r9s.selectedCount(count),
                      style: R9Type.body.copyWith(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ds.ink,
                      ),
                    ),
                    if (_lockedInstanceCount > 0)
                      Text(
                        r9s.batchLockedHint(_lockedInstanceCount),
                        style: R9Type.meta.copyWith(color: ds.muted),
                      ),
                  ],
                ),
              ),
              R9Button(
                label: all ? r9s.deselectAll : r9s.selectAll,
                small: true,
                variant: R9ButtonVariant.ghost,
                onPressed: _batchBusy || _selectableIds.isEmpty
                    ? null
                    : _toggleSelectAll,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              R9Button(
                label: r9s.batchComplete,
                small: true,
                icon: Icons.check,
                onPressed: canAct ? () => _batchComplete(context) : null,
              ),
              R9Button(
                label: r9s.batchDelete,
                small: true,
                variant: R9ButtonVariant.danger,
                icon: Icons.delete_outline,
                onPressed: canAct ? () => _batchDelete(context) : null,
              ),
              R9Button(
                label: r9s.batchSetDue,
                small: true,
                icon: Icons.event_outlined,
                onPressed: canAct ? () => _batchSetDue(context) : null,
              ),
              R9Button(
                label: r9s.batchSetCalendar,
                small: true,
                icon: Icons.calendar_today_outlined,
                onPressed: canAct ? () => _batchSetCalendar(context) : null,
              ),
              R9Button(
                key: const ValueKey('todo-batch:pin-top'),
                label: r9s.batchPinTop,
                small: true,
                icon: Icons.push_pin_outlined,
                onPressed: canAct
                    ? () => _batchPin(context, TodoPinPosition.top)
                    : null,
              ),
              R9Button(
                key: const ValueKey('todo-batch:pin-bottom'),
                label: r9s.batchPinBottom,
                small: true,
                icon: Icons.push_pin_outlined,
                onPressed: canAct
                    ? () => _batchPin(context, TodoPinPosition.bottom)
                    : null,
              ),
              R9Button(
                key: const ValueKey('todo-batch:unpin'),
                label: r9s.batchUnpin,
                small: true,
                variant: R9ButtonVariant.ghost,
                onPressed: canAct ? () => _batchPin(context, null) : null,
              ),
            ],
          ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _head(
    BuildContext context,
    WidgetRef ref,
    DateTime today,
    R9Workspace workspace,
    List<Todo> active, {
    required int unscheduledCount,
    required int openCount,
    required int topLevelOpenCount,
  }) {
    final ds = context.r9;
    final count = switch (workspace.todoMode) {
      R9TodoMode.due => r9s.dueOn(r9Md(workspace.browseDate)),
      R9TodoMode.all when workspace.includeSubtasks =>
        r9s.openItems(openCount),
      R9TodoMode.all => r9s.openItemsTopLevel(topLevelOpenCount),
      R9TodoMode.unscheduled => r9s.openItems(active.length),
    };
    final tabs = R9Segmented<R9TodoMode>(
      value: workspace.todoMode,
      onChanged: (mode) {
        ref.read(r9WorkspaceProvider.notifier).setTodoMode(mode);
      },
      options: [
        R9SegmentedOption(R9TodoMode.unscheduled, r9s.unplanned),
        R9SegmentedOption(R9TodoMode.all, r9s.allTodos),
        R9SegmentedOption(R9TodoMode.due, r9s.due),
      ],
    );
    if (!context.r9Desktop) {
      // Phone head lives in `_mobileFilters`; `_head` is the desktop band.
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Row(
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: tabs,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            flex: 2,
            child: Text(
              count,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.meta.copyWith(color: ds.muted),
            ),
          ),
          if (workspace.todoMode == R9TodoMode.all) ...[
            _includeSubtasksToggle(context, ref, workspace),
            const SizedBox(width: 8),
          ],
          R9Button(
            label: r9s.select,
            small: true,
            icon: Icons.checklist,
            onPressed: _selectionMode || _selectableIds.isEmpty
                ? null
                : _enterSelection,
          ),
          const SizedBox(width: 8),
          R9Button(
            label: r9s.unplannedCount(unscheduledCount),
            small: true,
            icon: R9Icons.plan,
            onPressed: () => _openPlanning(context, ref),
          ),
        ],
      ),
    );
  }

  /// Compact two-option switch for the flat all-todos scope. Uses the same
  /// segment vocabulary as the mode tabs; `FittedBox` keeps narrow desktops
  /// and large text scales from overflowing the head row.
  Widget _includeSubtasksToggle(
    BuildContext context,
    WidgetRef ref,
    R9Workspace workspace,
  ) {
    final toggle = R9Segmented<bool>(
      value: workspace.includeSubtasks,
      mini: true,
      onChanged: (value) => ref
          .read(r9WorkspaceProvider.notifier)
          .setIncludeSubtasks(value),
      options: [
        R9SegmentedOption(true, r9s.includeSubtasks),
        R9SegmentedOption(false, r9s.onlyTopLevel),
      ],
    );
    if (!context.r9Desktop) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: toggle,
          ),
        ),
      );
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: toggle,
    );
  }

  /// One source of truth for whether a filter is active on the todo page.
  bool _hasActiveFilter(R9Workspace workspace) =>
      workspace.calendarFilterId != null ||
      workspace.tagFilterId != null ||
      workspace.spaceFilter != null ||
      workspace.autonomyFilter != null;

  /// mobile.js `.m-filters`: the three modes stretched across the width with a
  /// single 44px filter button on the right, hairline below. Unlike desktop,
  /// there is no count line — each group header carries its own count.
  Widget _mobileFilters(
    BuildContext context,
    WidgetRef ref,
    R9Workspace workspace,
    int unscheduledCount,
  ) {
    final ds = context.r9;
    final tabs = R9Segmented<R9TodoMode>(
      value: workspace.todoMode,
      expanded: true,
      onChanged: (mode) {
        ref.read(r9WorkspaceProvider.notifier).setTodoMode(mode);
      },
      options: [
        R9SegmentedOption(R9TodoMode.unscheduled, r9s.unplanned),
        R9SegmentedOption(R9TodoMode.all, r9s.allTodos),
        R9SegmentedOption(R9TodoMode.due, r9s.due),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.lineSoft)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(
              children: [
                Expanded(child: tabs),
                const SizedBox(width: 8),
                R9IconButton(
                  icon: Icons.filter_alt_outlined,
                  size: R9Size.touchTarget,
                  iconSize: 17,
                  tooltip: _hasActiveFilter(workspace)
                      ? r9s.filtered
                      : r9s.filter,
                  onPressed: () => showFilterSheet(context, ref),
                ),
              ],
            ),
          ),
          // R9.1 §54: the phone Todo page opens the same planning sheet as the
          // Calendar footer; this is what _openPlanning's mobile branch serves.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            child: R9Button(
              key: const ValueKey('todo:planning-entry'),
              label: r9s.planningEntry(unscheduledCount),
              icon: R9Icons.plan,
              variant: R9ButtonVariant.ghost,
              small: true,
              stretch: true,
              onPressed: () => _openPlanning(context, ref),
            ),
          ),
        ],
      ),
    );
  }

  void _openPlanning(BuildContext context, WidgetRef ref) {
    // The rail is desktop furniture; a phone gets the prototype's planning
    // sheet (`mobile.js mobilePlanSheet`) instead of a Week view with no rail.
    if (!context.r9Desktop) {
      showR9PlanningSheet(
        context,
        ref,
        today: r9Day(ref.read(r9ClockProvider)),
        strings: R9CalendarStrings.of(context),
      );
      return;
    }
    ref.read(r9WorkspaceProvider.notifier)
      ..pushView(R9View.calendar)
      ..setPlanOpen(true);
    ref
        .read(calendarViewModeProvider.notifier)
        .setViewMode(CalendarViewMode.week);
  }

  Widget _rail(
    BuildContext context,
    WidgetRef ref,
    DateTime today,
    R9Workspace workspace,
    Map<int, Calendar> calendars,
    Map<String, TaskInstanceState> stateMap, {
    required List<Todo> todos,
  }) {
    final ds = context.r9;
    final length = context.r9Desktop ? 7 : 5;
    final start = workspace.railStart ?? r9AddDays(workspace.browseDate, -1);
    final days = List.generate(length, (index) => r9AddDays(start, index));
    int countFor(DateTime day) {
      var count = 0;
      for (final todo in todos) {
        if (todo.parentId != null) continue;
        if (r9TodoDone(todo) || r9TodoCancelled(todo)) continue;
        if (r9TodoRecurring(todo)) {
          final occurrence = r9OccurrenceOn(todo, day);
          if (occurrence == null) continue;
          // A settled instance is not a pending deadline: the day strip must
          // count exactly the rows the due list will show.
          final state =
              stateMap[r9TodoOccurrenceKey(todo, occurrence.occurrenceId)];
          if (r9InstanceSettled(state)) continue;
          count++;
        } else if (todo.dueDate != null && r9SameDay(todo.dueDate!, day)) {
          count++;
        }
      }
      return count;
    }

    if (!context.r9Desktop) {
      // mobile.js `.m-rail`: date title (no chevron), the five-day strip, and
      // 回今天 under the strip. `.mrail-today`'s `align-self:flex-end` never
      // applies (the parent is a block container), so the live prototype paints
      // it at the left edge. The filter lives in the pinned `.m-filters` row
      // above, and the week-jump row is desktop furniture.
      return Padding(
        padding: const EdgeInsets.fromLTRB(0, 6, 0, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                InkWell(
                  onTap: () => _pickDate(context, ref, workspace.browseDate),
                  borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 11,
                          color: ds.faint,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          r9Md(workspace.browseDate),
                          style: R9Type.meta.copyWith(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: ds.ink2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                for (final day in days)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _RailDay(
                        day: day,
                        today: today,
                        selected: r9SameDay(day, workspace.browseDate),
                        count: countFor(day),
                        onTap: () {
                          ref.read(r9WorkspaceProvider.notifier)
                            ..setBrowseDate(day)
                            ..setTodoMode(R9TodoMode.due);
                        },
                      ),
                    ),
                  ),
              ],
            ),
            // mobile.js `.m-rail` is a block container, so `.mrail-today`'s
            // `align-self:flex-end` never applies: the live prototype paints
            // 回今天 at the left edge, under the strip.
            Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                onTap: () =>
                    ref.read(r9WorkspaceProvider.notifier).resetRailToToday(),
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                // mobile.js `.mrail-today`: a bare 32px text button under the
                // strip — not a boxed ghost button.
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.center,
                  child: Text(
                    r9s.backToToday,
                    style: R9Type.meta.copyWith(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: ds.muted,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // todo.js `rail()` emits the title and the two ghost buttons as
          // direct children of `.todo-rail`; the CSS rules for a `.rail-top`
          // wrapper never apply. Measured in the live prototype, 回今天 and
          // 筛选 sit on their own row, left-aligned under the title.
          Row(
            children: [
              InkWell(
                onTap: () => _pickDate(context, ref, workspace.browseDate),
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 12,
                        color: ds.faint,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        r9Md(workspace.browseDate),
                        style: R9Type.rowTitle.copyWith(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ds.ink,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        r9WeekdayShort(workspace.browseDate),
                        style: R9Type.meta.copyWith(color: ds.muted),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.expand_more, size: 12, color: ds.faint),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              R9Button(
                label: r9s.backToToday,
                small: true,
                variant: R9ButtonVariant.ghost,
                onPressed: () =>
                    ref.read(r9WorkspaceProvider.notifier).resetRailToToday(),
              ),
              const SizedBox(width: 4),
              R9Button(
                label: _hasActiveFilter(workspace) ? r9s.filtered : r9s.filter,
                small: true,
                variant: R9ButtonVariant.ghost,
                icon: Icons.filter_alt_outlined,
                onPressed: () => showFilterSheet(context, ref),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              for (final day in days)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: _RailDay(
                      day: day,
                      today: today,
                      selected: r9SameDay(day, workspace.browseDate),
                      count: countFor(day),
                      onTap: () {
                        ref.read(r9WorkspaceProvider.notifier)
                          ..setBrowseDate(day)
                          ..setTodoMode(R9TodoMode.due);
                      },
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          // Week navigation lives below the strip (prototype `.rail-nav`,
          // left-aligned): 上一周 · 远跳 · 下一周.
          Row(
            children: [
              _RailNavButton(
                label: r9s.prevWeek,
                icon: Icons.chevron_left,
                onTap: () => ref
                    .read(r9WorkspaceProvider.notifier)
                    .setBrowseDate(r9AddDays(workspace.browseDate, -7)),
              ),
              const SizedBox(width: 4),
              _RailNavButton(
                label: r9s.jumpToDate,
                onTap: () => _pickDate(context, ref, workspace.browseDate),
              ),
              const SizedBox(width: 4),
              _RailNavButton(
                label: r9s.nextWeek,
                icon: Icons.chevron_right,
                iconAfter: true,
                onTap: () => ref
                    .read(r9WorkspaceProvider.notifier)
                    .setBrowseDate(r9AddDays(workspace.browseDate, 7)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _spaceLabel(SpaceRecord space) {
    final r9s = R9Strings();
    if (space.slug == personalSpaceSlug) return r9s.spacePersonal;
    if (space.slug == sharedSpaceSlug) return r9s.spaceShared;
    return space.name;
  }

  Widget _spaceFilterBar(
    BuildContext context,
    WidgetRef ref,
    R9Workspace workspace,
  ) {
    final r9s = R9Strings();
    final spaces =
        ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    if (spaces.isEmpty) return const SizedBox.shrink();
    final ds = context.r9;
    final gutter = context.r9Desktop ? 30.0 : 16.0;
    return Container(
      height: 40,
      alignment: Alignment.centerLeft,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        children: [
          _SpaceFilterChip(
            label: r9s.allSpaces,
            selected: workspace.spaceFilter == null,
            color: ds.muted,
            onTap: () =>
                ref.read(r9WorkspaceProvider.notifier).setSpaceFilter(null),
          ),
          for (final space in spaces)
            _SpaceFilterChip(
              label: _spaceLabel(space),
              selected: workspace.spaceFilter == space.slug,
              color: r9ColorFromHex(space.color),
              onTap: () => ref
                  .read(r9WorkspaceProvider.notifier)
                  .setSpaceFilter(space.slug),
            ),
        ],
      ),
    );
  }

  Widget _filterLine(
    BuildContext context,
    WidgetRef ref,
    R9Workspace workspace,
    Map<int, Calendar> calendars,
  ) {
    final ds = context.r9;
    final calendar = workspace.calendarFilterId == null
        ? null
        : calendars[workspace.calendarFilterId];
    final tags = ref.watch(r9TagsProvider);
    Tag? tag;
    for (final candidate in tags) {
      if (candidate.id == workspace.tagFilterId) tag = candidate;
    }
    SpaceRecord? space;
    final spaces = ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    if (workspace.spaceFilter != null) {
      for (final candidate in spaces) {
        if (candidate.slug == workspace.spaceFilter) space = candidate;
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Text(r9s.filter, style: R9Type.meta.copyWith(color: ds.muted)),
          const SizedBox(width: 8),
          if (workspace.spaceFilter != null)
            R9Chip(
              label: space != null ? _spaceLabel(space) : workspace.spaceFilter!,
              leading: R9Dot(
                color: space != null
                    ? r9ColorFromHex(space.color)
                    : ds.muted,
                size: 6,
              ),
              onRemove: () =>
                  ref.read(r9WorkspaceProvider.notifier).setSpaceFilter(null),
            ),
          if (calendar != null)
            R9Chip(
              label: calendar.name,
              leading: R9Dot(
                color: r9CalendarColor(calendars, calendar.id, context),
                size: 6,
              ),
              onRemove: () => ref
                  .read(r9WorkspaceProvider.notifier)
                  .setFilter(
                    tagId: workspace.tagFilterId,
                    autonomy: workspace.autonomyFilter,
                  ),
            ),
          if (tag != null) ...[
            const SizedBox(width: 6),
            R9Chip(
              label: '# ${tag.name}',
              leading: R9Dot(color: r9ColorFromHex(tag.color), size: 6),
              onRemove: () => ref
                  .read(r9WorkspaceProvider.notifier)
                  .setFilter(
                    calendarId: workspace.calendarFilterId,
                    autonomy: workspace.autonomyFilter,
                  ),
            ),
          ],
          if (workspace.autonomyFilter != null) ...[
            const SizedBox(width: 6),
            R9Chip(
              label: r9s.autonomyLabel(workspace.autonomyFilter),
              leading: R9Dot(
                color: workspace.autonomyFilter == aiAutonomyHumanRequired
                    ? ds.warn
                    : ds.primary,
                size: 6,
              ),
              onRemove: () =>
                  ref.read(r9WorkspaceProvider.notifier).clearAutonomyFilter(),
            ),
          ],
          const SizedBox(width: 8),
          R9Button(
            label: r9s.clear,
            small: true,
            variant: R9ButtonVariant.ghost,
            onPressed: () =>
                ref.read(r9WorkspaceProvider.notifier).clearFilter(),
          ),
        ],
      ),
    );
  }

  Widget _unscheduledList(
    BuildContext context,
    WidgetRef ref, {
    required DateTime today,
    required List<Todo> todos,
    required Map<int, Calendar> calendars,
    required Map<int, List<TaskAllocationCalendarItem>> allocationMap,
    required bool hasFilter,
  }) {
    // todo.js: `withDue.sort((a,b) => (a.due.date||'').localeCompare(b.due.date||'')
    // || b.priority - a.priority)` — the deadline's DAY decides the order, and
    // same-day items go by priority. Comparing the full instant instead pushed
    // a 17:00 deadline below every date-only item of the same day.
    final sortMode = ref.watch(todoSortModeProvider);
    var withDue = todos.where((todo) => todo.dueDate != null).toList()
      ..sort((a, b) {
        final da = r9Day(a.dueDate!);
        final db = r9Day(b.dueDate!);
        final byDate = da.compareTo(db);
        return byDate != 0 ? byDate : b.priority.compareTo(a.priority);
      });
    var noDue = todos.where((todo) => todo.dueDate == null).toList()
      ..sort((a, b) => b.priority.compareTo(a.priority));
    withDue = applyTodoPins(
      applyTodoSortMode(withDue, sortMode, (todo) => todo),
      (todo) => todo,
    );
    noDue = applyTodoPins(
      applyTodoSortMode(noDue, sortMode, (todo) => todo),
      (todo) => todo,
    );

    if (withDue.isEmpty && noDue.isEmpty) {
      if (hasFilter) {
        return R9EmptyState(
          title: r9s.noMatchingTodos,
          body: r9s.noMatchingBody,
          action: R9Button(
            label: r9s.clearFilters,
            variant: R9ButtonVariant.primary,
            onPressed: () =>
                ref.read(r9WorkspaceProvider.notifier).clearFilter(),
          ),
        );
      }
      return R9EmptyState(
        title: r9s.allPlannedTitle,
        body: r9s.allPlannedBody,
        action: R9Button(
          label: r9s.createTodo,
          onPressed: () => openR9Composer(
            ref,
            R9ComposerSeed(
              origin: R9ComposerOrigin.todo,
              date: today,
              fresh: true,
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (withDue.isNotEmpty) ...[
          _subHead(context, r9s.dueUnplanned, withDue.length),
          ..._unscheduledRows(
            context,
            ref,
            withDue,
            today,
            calendars,
            allocationMap: allocationMap,
            reorderKey: 'todo-reorder-unscheduled-due',
            sortMode: sortMode,
          ),
        ],
        if (noDue.isNotEmpty) ...[
          _subHead(context, r9s.noDueUnplanned, noDue.length),
          ..._unscheduledRows(
            context,
            ref,
            noDue,
            today,
            calendars,
            allocationMap: allocationMap,
            reorderKey: 'todo-reorder-unscheduled-none',
            sortMode: sortMode,
          ),
        ],
      ],
    );
  }

  Widget _subHead(BuildContext context, String label, int count) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Row(
        children: [
          Text(
            label,
            style: R9Type.body.copyWith(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ds.ink,
            ),
          ),
          const SizedBox(width: 8),
          Text('$count', style: R9Type.meta.copyWith(color: ds.muted)),
        ],
      ),
    );
  }

  Widget _allList(
    BuildContext context,
    WidgetRef ref, {
    required DateTime today,
    required List<Todo> todos,
    required List<Todo> completed,
    required Map<int, Calendar> calendars,
    required R9Workspace workspace,
    required Map<String, TaskInstanceState> stateMap,
    required Map<int, List<TaskAllocationCalendarItem>> allocationMap,
    required List<R9RecentDone> recent,
    required Map<int, Todo> todoById,
    required TodoHierarchy hierarchy,
    required bool reorderable,
    required bool hasFilter,
  }) {
    final showDone = !(ref.watch(hideCompletedProvider).valueOrNull ?? false);
    final sixThings = ref.watch(sixThingsModeProvider);
    final lookbackDays = ref.watch(todoOverdueLookbackProvider);
    final overdueSince = r9AddDays(today, -lookbackDays);

    // §8.4: a row completed from any surface keeps its place for ~5s. A series
    // is never "done" as an object, so only its finished instance is pinned.
    final pinnedIds = {for (final record in recent) record.todoId};
    final liveActive = [
      for (final todo in todos)
        if (!(pinnedIds.contains(todo.id) && !r9TodoRecurring(todo))) todo,
    ];

    var overdue = <Todo>[];
    var dueToday = <Todo>[];
    var series = <Todo>[];
    var later = <Todo>[];
    var none = <Todo>[];
    for (final todo in liveActive) {
      final isDone = _isDoneToday(todo, today, stateMap);
      final isOverdue = _isOverdue(todo, today, stateMap);
      final isToday = _isDueToday(todo, today, stateMap);
      if (r9TodoRecurring(todo)) {
        if (isOverdue && !isToday) {
          overdue.add(todo);
        } else if (isToday && !isDone) {
          dueToday.add(todo);
        } else {
          series.add(todo);
        }
        continue;
      }
      final due = todo.dueDate;
      if (due == null) {
        none.add(todo);
      } else if (isToday) {
        dueToday.add(todo);
      } else if (isOverdue) {
        // §43: the overdue lookback bounds how far back the Overdue group
        // reaches. Older rows stay stored and searchable, just hidden here.
        if (!r9Day(due).isBefore(overdueSince)) overdue.add(todo);
      } else if (r9Day(due).isAfter(today)) {
        later.add(todo);
      } else {
        none.add(todo);
      }
    }
    overdue.sort((a, b) => _sortDue(a, b, today));
    dueToday.sort((a, b) => _sortDue(a, b, today));
    later.sort((a, b) => _sortDue(a, b, today));
    none.sort((a, b) => b.priority.compareTo(a.priority));
    series.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final sortMode = ref.watch(todoSortModeProvider);
    List<Todo> orderedGroup(List<Todo> group) => applyTodoPins(
      applyTodoSortMode(group, sortMode, (todo) => todo),
      (todo) => todo,
    );
    overdue = orderedGroup(overdue);
    dueToday = orderedGroup(dueToday);
    later = orderedGroup(later);
    none = orderedGroup(none);
    series = orderedGroup(series);

    // Pinned records merge into the group they came from, exactly once.
    final present = <int>{
      ...overdue.map((t) => t.id),
      ...dueToday.map((t) => t.id),
      ...series.map((t) => t.id),
      ...later.map((t) => t.id),
      ...none.map((t) => t.id),
    };
    List<R9RecentDone> pinnedIn(String group) => [
      for (final record in recent)
        if (record.group == group &&
            todoById[record.todoId] != null &&
            !present.contains(record.todoId))
          record,
    ];

    final done = [
      for (final todo in completed)
        if (!pinnedIds.contains(todo.id)) todo,
    ];

    // Row hierarchy decoration is derived from the shared index, never from a
    // per-row query. Invalid parents yield null callbacks, so a path click only
    // opens a valid direct parent in this row's hierarchy.
    List<Todo>? ancestorPathFor(Todo todo) {
      final path = hierarchy.ancestorPath(todo.id);
      return path.isEmpty ? null : path;
    }

    VoidCallback? onOpenParentFor(Todo todo) {
      final parentId = todo.parentId;
      if (parentId == null) return null;
      final parent = hierarchy.byId[parentId];
      if (parent == null || hierarchy.ancestorPath(todo.id).isEmpty) return null;
      return () => ref.read(r9WorkspaceProvider.notifier).openTodo(parent.id);
    }

    VoidCallback? onOpenSubtasksFor(Todo todo) =>
        hierarchy.statsFor(todo.id).hasChildren
            ? () => ref.read(r9WorkspaceProvider.notifier).openTodo(todo.id)
            : null;

    Widget pinnedRow(R9RecentDone record) {
      final todo = todoById[record.todoId]!;
      final selectable = _noteRow(todo, record.occurrence, done: true);
      return R9TodoRow(
        todo: todo,
        today: today,
        calendars: calendars,
        occurrenceId: record.occurrence,
        done: true,
        completedAt: record.surfaceDate,
        showDue: false,
        compact: !context.r9Desktop,
        selectionMode: _selectionMode,
        selected: _selected.contains(todo.id),
        selectable: selectable,
        onSelect: selectable ? () => _toggleSelected(todo.id) : null,
        onLongPress: selectable ? () => _enterSelection(todo.id) : null,
        ancestorPath: ancestorPathFor(todo),
        descendantStats: hierarchy.statsFor(todo.id),
        onOpenParent: onOpenParentFor(todo),
        onOpenSubtasks: onOpenSubtasksFor(todo),
        onToggle: () => _toggle(
          context,
          ref,
          todo,
          record.occurrence,
          done: true,
          group: record.group,
        ),
        onOpen: () => ref
            .read(r9WorkspaceProvider.notifier)
            .openTodo(todo.id, occurrence: record.occurrence),
      );
    }

    Widget liveRow(Todo todo, String group, {int? reorderIndex}) {
      final occurrence = r9TodoRecurring(todo)
          ? r9OccurrenceOn(todo, today)
          : null;
      final occurrenceId = occurrence?.occurrenceId;
      final state = occurrenceId == null
          ? null
          : stateMap[r9TodoOccurrenceKey(todo, occurrenceId)];
      final skipped = r9InstanceSkipped(state);
      // A skipped instance no longer represents today. Keep the series row
      // neutral (it still needs future planning) but never bind it to the
      // skipped date's occurrence id, and never print that date as a deadline.
      final rowOccurrenceId = skipped ? null : occurrenceId;
      final rowOccurrence = skipped ? null : occurrence;
      // U181: a series-level row has no single completion state — it stays
      // neutral and its check asks which instance instead of claiming one.
      final neutral = r9TodoRecurring(todo) && rowOccurrenceId == null;
      final doneState = rowOccurrenceId == null
          ? null
          : r9InstanceCompleted(state);
      final selectable = _noteRow(
        todo,
        rowOccurrenceId,
        done: neutral ? false : (doneState ?? false),
      );
      return R9TodoRow(
        todo: todo,
        today: today,
        calendars: calendars,
        occurrenceId: rowOccurrenceId,
        occurrenceDue: rowOccurrence == null
            ? null
            : r9OccurrenceDue(rowOccurrence),
        occurrenceHasTime: rowOccurrence == null
            ? null
            : r9OccurrenceHasTime(rowOccurrence),
        done: neutral ? false : doneState,
        neutral: neutral,
        selectionMode: _selectionMode,
        selected: _selected.contains(todo.id),
        selectable: selectable,
        onSelect: selectable ? () => _toggleSelected(todo.id) : null,
        onLongPress: selectable ? () => _enterSelection(todo.id) : null,
        ancestorPath: ancestorPathFor(todo),
        descendantStats: hierarchy.statsFor(todo.id),
        onOpenParent: onOpenParentFor(todo),
        onOpenSubtasks: onOpenSubtasksFor(todo),
        // A skipped instance has no deadline to report; the next live
        // occurrence will supply one.
        showDue: skipped ? false : null,
        compact: !context.r9Desktop,
        plannedAt: _plannedAt(
          allocationMap[todo.id],
          occurrenceId: rowOccurrenceId,
          recurring: r9TodoRecurring(todo),
        ),
        onToggle: neutral
            ? () => _completeSeries(context, ref, todo, group: group)
            : () => _toggle(
                context,
                ref,
                todo,
                rowOccurrenceId,
                done: doneState ?? false,
                group: group,
              ),
        onOpen: () => ref
            .read(r9WorkspaceProvider.notifier)
            .openTodo(todo.id, occurrence: rowOccurrenceId),
        onArrange: neutral
            ? () => _arrangeSeries(context, ref, todo, group: group)
            : () => showArrangeSheet(
                context,
                ref,
                todo: todo,
                occurrenceId: rowOccurrenceId,
              ),
        onDelete: rowOccurrenceId == null
            ? () => _delete(context, ref, todo)
            : () => _skipInstance(context, ref, todo, rowOccurrenceId),
        deleteLabel: rowOccurrenceId != null
            ? r9s.skipThisOccurrence
            : r9TodoRecurring(todo)
            ? r9s.deleteWholeSeries
            : r9s.moveToTrash,
        onPinTop: _pinActions(context, ref, todo, enabled: rowOccurrenceId == null).onPinTop,
        onPinBottom: _pinActions(context, ref, todo, enabled: rowOccurrenceId == null).onPinBottom,
        onUnpin: _pinActions(context, ref, todo, enabled: rowOccurrenceId == null).onUnpin,
        reorderIndex: reorderIndex,
      );
    }

    final children = <Widget>[
      ..._groupSection(
        context,
        ref,
        key: 'todo:overdue',
        label: r9s.overdue,
        pinned: pinnedIn('overdue').map(pinnedRow).toList(),
        todos: overdue,
        count: overdue.length + pinnedIn('overdue').length,
        workspace: workspace,
        sortMode: sortMode,
        reorderable: reorderable,
        render: (todo, reorderIndex) =>
            liveRow(todo, 'overdue', reorderIndex: reorderIndex),
      ),
      ..._groupSection(
        context,
        ref,
        key: 'todo:today',
        label: r9s.dueToday,
        pinned: pinnedIn('today').map(pinnedRow).toList(),
        todos: sixThings
            ? applyTodoPins(_sixThingsOrder(dueToday), (todo) => todo)
            : dueToday,
        count: dueToday.length + pinnedIn('today').length,
        workspace: workspace,
        sortMode: sortMode,
        reorderable: reorderable,
        render: (todo, reorderIndex) =>
            liveRow(todo, 'today', reorderIndex: reorderIndex),
        slotCap: sixThings ? 6 : null,
      ),
      ..._groupSection(
        context,
        ref,
        key: 'todo:series',
        label: r9s.recurringSeries,
        pinned: pinnedIn('series').map(pinnedRow).toList(),
        todos: series,
        count: series.length + pinnedIn('series').length,
        workspace: workspace,
        sortMode: sortMode,
        reorderable: reorderable,
        render: (todo, reorderIndex) =>
            liveRow(todo, 'series', reorderIndex: reorderIndex),
      ),
      ..._groupSection(
        context,
        ref,
        key: 'todo:later',
        label: r9s.later,
        pinned: pinnedIn('later').map(pinnedRow).toList(),
        todos: later,
        count: later.length + pinnedIn('later').length,
        workspace: workspace,
        sortMode: sortMode,
        reorderable: reorderable,
        render: (todo, reorderIndex) =>
            liveRow(todo, 'later', reorderIndex: reorderIndex),
      ),
      ..._groupSection(
        context,
        ref,
        key: 'todo:none',
        label: r9s.noDue,
        pinned: pinnedIn('none').map(pinnedRow).toList(),
        todos: none,
        count: none.length + pinnedIn('none').length,
        workspace: workspace,
        sortMode: sortMode,
        reorderable: reorderable,
        render: (todo, reorderIndex) =>
            liveRow(todo, 'none', reorderIndex: reorderIndex),
      ),
      if (showDone && done.isNotEmpty)
        ..._groupSection(
          context,
          ref,
          key: 'todo:done',
          label: r9s.completed,
          pinned: const [],
          todos: done,
          count: done.length,
          workspace: workspace,
          fallbackOpen: false,
          reorderable: false,
          render: (todo, reorderIndex) {
            final selectable = _noteRow(todo, null, done: true);
            return R9TodoRow(
              todo: todo,
              today: today,
              calendars: calendars,
              done: true,
              compact: !context.r9Desktop,
              completedAt: todo.completedAt,
              showDue: false,
              plannedAt: null,
              selectionMode: _selectionMode,
              selected: _selected.contains(todo.id),
              selectable: selectable,
              onSelect: selectable ? () => _toggleSelected(todo.id) : null,
              onLongPress: selectable ? () => _enterSelection(todo.id) : null,
              ancestorPath: ancestorPathFor(todo),
              descendantStats: hierarchy.statsFor(todo.id),
              onOpenParent: onOpenParentFor(todo),
              onOpenSubtasks: onOpenSubtasksFor(todo),
              onToggle: () => _toggle(context, ref, todo, null, done: true),
              onOpen: () =>
                  ref.read(r9WorkspaceProvider.notifier).openTodo(todo.id),
            );
          },
        ),
    ];
    if (children.isEmpty) {
      return R9EmptyState(
        title: r9s.noMatchingTodos,
        body: r9s.noMatchingBody,
        action: hasFilter
            ? R9Button(
                label: r9s.clearFilters,
                variant: R9ButtonVariant.primary,
                onPressed: () =>
                    ref.read(r9WorkspaceProvider.notifier).clearFilter(),
              )
            : R9Button(
                label: r9s.createTodo,
                onPressed: () => openR9Composer(
                  ref,
                  R9ComposerSeed(
                    origin: R9ComposerOrigin.todo,
                    date: today,
                    fresh: true,
                  ),
                ),
              ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _dueList(
    BuildContext context,
    WidgetRef ref, {
    required DateTime today,
    required DateTime browse,
    required List<Todo> todos,
    required List<Todo> completed,
    required Map<int, Calendar> calendars,
    required R9Workspace workspace,
    required Map<String, TaskInstanceState> stateMap,
    required Map<int, List<TaskAllocationCalendarItem>> allocationMap,
    required List<R9RecentDone> recent,
    required Map<int, Todo> todoById,
    required List<TaskInstanceState> instanceStates,
    required Map<String, Todo> todoBySync,
    required bool hasFilter,
  }) {
    final rows = <(Todo, String?, bool)>[];
    for (final todo in todos) {
      if (r9TodoRecurring(todo)) {
        final occurrence = r9OccurrenceOn(todo, browse);
        if (occurrence == null) continue;
        final state =
            stateMap[r9TodoOccurrenceKey(todo, occurrence.occurrenceId)];
        // Completed and skipped instances are both settled. The due list is a
        // list of open deadlines, so neither belongs in its main section.
        if (r9InstanceSettled(state)) continue;
        rows.add((todo, occurrence.occurrenceId, false));
      } else if (todo.dueDate != null && r9SameDay(todo.dueDate!, browse)) {
        rows.add((todo, null, false));
      }
    }
    rows.sort((a, b) {
      final at = _rowDue(a.$1, browse);
      final bt = _rowDue(b.$1, browse);
      final byDay = r9Day(at).compareTo(r9Day(bt));
      if (byDay != 0) return byDay;
      final am = _rowHasTime(a.$1, browse)
          ? at
          : DateTime(at.year, at.month, at.day, 23, 59);
      final bm = _rowHasTime(b.$1, browse)
          ? bt
          : DateTime(bt.year, bt.month, bt.day, 23, 59);
      final byClock = am.compareTo(bm);
      return byClock != 0 ? byClock : b.$1.priority.compareTo(a.$1.priority);
    });
    final sortMode = ref.watch(todoSortModeProvider);
    if (sortMode != TodoSortMode.defaultOrder) {
      final ordered = applyTodoSortMode(rows, sortMode, (row) => row.$1);
      rows
        ..clear()
        ..addAll(ordered);
    }
    // Pins keep their edge inside the due list too; the row builder below
    // receives the index only when the group can be dragged.
    final pinnedRows = applyTodoPins(rows, (row) => row.$1);
    if (!identical(pinnedRows, rows)) {
      rows
        ..clear()
        ..addAll(pinnedRows);
    }

    final pinned = [
      for (final record in recent)
        if (record.surfaceDate != null &&
            r9SameDay(record.surfaceDate!, browse) &&
            todoById[record.todoId] != null)
          record,
    ];
    final pinnedIds = {for (final record in pinned) record.todoId};

    // A finished plain to-do completed on this date, plus a series instance
    // whose completion was stamped on this date.
    final done = <(Todo, String?)>[
      for (final todo in completed)
        if (todo.completedAt != null &&
            r9SameDay(todo.completedAt!, browse) &&
            !pinnedIds.contains(todo.id))
          (todo, null),
      for (final state in instanceStates)
        if (state.status == 'completed' &&
            state.completedAt != null &&
            r9SameDay(state.completedAt!, browse) &&
            todoBySync[state.todoSyncId] != null &&
            !pinnedIds.contains(todoBySync[state.todoSyncId]!.id))
          (todoBySync[state.todoSyncId]!, state.occurrenceId),
    ];

    if (rows.isEmpty && done.isEmpty && pinned.isEmpty) {
      if (hasFilter) {
        return R9EmptyState(
          title: r9s.noMatchingTodos,
          body: r9s.noMatchingBody,
          action: R9Button(
            label: r9s.clearFilters,
            variant: R9ButtonVariant.primary,
            onPressed: () =>
                ref.read(r9WorkspaceProvider.notifier).clearFilter(),
          ),
        );
      }
      return R9EmptyState(
        title: r9s.noDueOn(r9Md(browse)),
        body: r9s.noDueOnBody,
        action: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            R9Button(
              label: r9s.createWithDue(r9MdShort(browse)),
              onPressed: () => openR9Composer(
                ref,
                R9ComposerSeed(
                  origin: R9ComposerOrigin.todo,
                  date: browse,
                  due: browse,
                  fresh: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            R9Button(
              label: r9s.createTodo,
              variant: R9ButtonVariant.ghost,
              onPressed: () => openR9Composer(
                ref,
                R9ComposerSeed(
                  origin: R9ComposerOrigin.todo,
                  date: browse,
                  fresh: true,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final groupOpen = workspace.groupOpen('todo:due:done', fallback: false);

    Widget dueRow(Todo todo, String? occurrenceId, {int? reorderIndex}) {
      final selectable = _noteRow(todo, occurrenceId);
      return R9TodoRow(
        todo: todo,
        today: today,
        calendars: calendars,
        occurrenceId: occurrenceId,
        // An instance prints ITS date and clock, never the series anchor.
        // Rebuilding `browse + series hour` lost the instance's timezone
        // and made a DATE series look like it had a clock.
        occurrenceDue: occurrenceId == null
            ? null
            : r9OccurrenceDue(r9OccurrenceOn(todo, browse)!),
        occurrenceHasTime: occurrenceId == null
            ? null
            : r9OccurrenceHasTime(r9OccurrenceOn(todo, browse)!),
        done: false,
        compact: !context.r9Desktop,
        selectionMode: _selectionMode,
        selected: _selected.contains(todo.id),
        selectable: selectable,
        onSelect: selectable ? () => _toggleSelected(todo.id) : null,
        onLongPress: selectable ? () => _enterSelection(todo.id) : null,
        plannedAt: _plannedAt(
          allocationMap[todo.id],
          occurrenceId: occurrenceId,
          recurring: r9TodoRecurring(todo),
        ),
        onToggle: () => _toggle(
          context,
          ref,
          todo,
          occurrenceId,
          done: false,
          group: 'today',
          surface: browse,
        ),
        onOpen: () => ref
            .read(r9WorkspaceProvider.notifier)
            .openTodo(todo.id, occurrence: occurrenceId),
        onArrange: () => showArrangeSheet(
          context,
          ref,
          todo: todo,
          occurrenceId: occurrenceId,
          date: browse,
        ),
        onDelete: occurrenceId == null
            ? () => _delete(context, ref, todo)
            : () => _skipInstance(context, ref, todo, occurrenceId),
        deleteLabel: occurrenceId != null
            ? r9s.skipThisOccurrence
            : r9TodoRecurring(todo)
            ? r9s.deleteWholeSeries
            : r9s.moveToTrash,
        onPinTop: _pinActions(context, ref, todo, enabled: occurrenceId == null).onPinTop,
        onPinBottom: _pinActions(context, ref, todo, enabled: occurrenceId == null).onPinBottom,
        onUnpin: _pinActions(context, ref, todo, enabled: occurrenceId == null).onUnpin,
      );
    }

    Widget pinnedRow(R9RecentDone record) {
      final todo = todoById[record.todoId]!;
      final selectable = _noteRow(todo, record.occurrence, done: true);
      return R9TodoRow(
        todo: todo,
        today: today,
        calendars: calendars,
        occurrenceId: record.occurrence,
        done: true,
        completedAt: record.surfaceDate,
        showDue: false,
        compact: !context.r9Desktop,
        selectionMode: _selectionMode,
        selected: _selected.contains(todo.id),
        selectable: selectable,
        onSelect: selectable ? () => _toggleSelected(todo.id) : null,
        onLongPress: selectable ? () => _enterSelection(todo.id) : null,
        onToggle: () => _toggle(
          context,
          ref,
          todoById[record.todoId]!,
          record.occurrence,
          done: true,
          group: record.group,
          surface: browse,
        ),
        onOpen: () => ref
            .read(r9WorkspaceProvider.notifier)
            .openTodo(record.todoId, occurrence: record.occurrence),
      );
    }

    Widget doneRow(Todo todo, String? occurrenceId) {
      final selectable = _noteRow(todo, occurrenceId, done: true);
      return R9TodoRow(
        todo: todo,
        today: today,
        calendars: calendars,
        occurrenceId: occurrenceId,
        done: true,
        showDue: false,
        compact: !context.r9Desktop,
        completedAt: todo.completedAt,
        selectionMode: _selectionMode,
        selected: _selected.contains(todo.id),
        selectable: selectable,
        onSelect: selectable ? () => _toggleSelected(todo.id) : null,
        onLongPress: selectable ? () => _enterSelection(todo.id) : null,
        onToggle: () => _toggle(
          context,
          ref,
          todo,
          occurrenceId,
          done: true,
          group: 'today',
          surface: browse,
        ),
        onOpen: () => ref
            .read(r9WorkspaceProvider.notifier)
            .openTodo(todo.id, occurrence: occurrenceId),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sortMode == TodoSortMode.custom && rows.isNotEmpty)
          R9ReorderableRows(
            key: const ValueKey('todo-reorder-due'),
            ids: [for (final row in rows) row.$1.id],
            rowBuilder: (context, index) =>
                dueRow(rows[index].$1, rows[index].$2, reorderIndex: index),
            onReorder: (oldIndex, newIndex) => _reorder(
              context,
              ref,
              [for (final row in rows) row.$1],
              oldIndex,
              newIndex,
            ),
          )
        else
          for (final (todo, occurrenceId, _) in rows)
            dueRow(todo, occurrenceId),
        for (final record in pinned) pinnedRow(record),
        if (done.isNotEmpty) ...[
          const SizedBox(height: 2),
          R9GroupHeader(
            label: r9s.completed,
            count: done.length,
            open: groupOpen,
            onTap: () => ref
                .read(r9WorkspaceProvider.notifier)
                .toggleGroup('todo:due:done', fallback: false),
          ),
          if (groupOpen)
            for (final (todo, occurrenceId) in done)
              doneRow(todo, occurrenceId),
        ],
      ],
    );
  }

  List<Widget> _groupSection(
    BuildContext context,
    WidgetRef ref, {
    required String key,
    required String label,
    required List<Widget> pinned,
    required List<Todo> todos,
    required int count,
    required R9Workspace workspace,
    required Widget Function(Todo todo, int? reorderIndex) render,
    TodoSortMode sortMode = TodoSortMode.defaultOrder,
    bool reorderable = true,
    bool fallbackOpen = true,
    int? slotCap,
  }) {
    if (todos.isEmpty && pinned.isEmpty) return const [];
    final open = workspace.groupOpen(key, fallback: fallbackOpen);
    final cap = slotCap ?? 3;
    // A closed group shows only its header (the prototype renders '' for the
    // body). Six Things keeps its six-row cap while open.
    final visible = open
        ? (slotCap == null ? todos : todos.take(cap).toList())
        : const <Todo>[];
    // Custom order: rows in an open, uncapped group can be dragged by their
    // handle. Six Things caps the group at six slots, so it stays fixed.
    final canReorder =
        reorderable && sortMode == TodoSortMode.custom && slotCap == null;
    return [
      R9GroupHeader(
        label: label,
        count: count,
        open: open,
        // mobile.js `mobileTodoList` groups use `.m-grp`: 44px, count at the
        // far right, a hairline under the row. Today's phone groups use the
        // `.m-h` form instead (count beside the label).
        countAtEnd: !context.r9Desktop,
        divider: !context.r9Desktop,
        onTap: () => ref
            .read(r9WorkspaceProvider.notifier)
            .toggleGroup(key, fallback: fallbackOpen),
      ),
      ...pinned,
      if (open && canReorder && visible.isNotEmpty)
        R9ReorderableRows(
          key: ValueKey('todo-reorder-$key'),
          ids: [for (final todo in visible) todo.id],
          rowBuilder: (context, index) =>
              render(visible[index], canReorder ? index : null),
          onReorder: (oldIndex, newIndex) =>
              _reorder(context, ref, visible, oldIndex, newIndex),
        )
      else
        ...visible.map((todo) => render(todo, null)),
    ];
  }

  List<Widget> _unscheduledRows(
    BuildContext context,
    WidgetRef ref,
    List<Todo> todos,
    DateTime today,
    Map<int, Calendar> calendars, {
    required Map<int, List<TaskAllocationCalendarItem>> allocationMap,
    required String reorderKey,
    required TodoSortMode sortMode,
  }) {
    if (sortMode != TodoSortMode.custom || todos.isEmpty) {
      return [
        for (final todo in todos)
          _row(
            context,
            ref,
            todo,
            today,
            calendars,
            allocationMap: allocationMap,
          ),
      ];
    }
    return [
      R9ReorderableRows(
        key: ValueKey(reorderKey),
        ids: [for (final todo in todos) todo.id],
        rowBuilder: (context, index) => _row(
          context,
          ref,
          todos[index],
          today,
          calendars,
          allocationMap: allocationMap,
          reorderIndex: index,
        ),
        onReorder: (oldIndex, newIndex) =>
            _reorder(context, ref, todos, oldIndex, newIndex),
      ),
    ];
  }

  Widget _row(
    BuildContext context,
    WidgetRef ref,
    Todo todo,
    DateTime today,
    Map<int, Calendar> calendars, {
    Map<int, List<TaskAllocationCalendarItem>> allocationMap = const {},
    int? reorderIndex,
  }) {
    final occurrence = r9TodoRecurring(todo)
        ? r9OccurrenceOn(todo, today)
        : null;
    final occurrenceId = occurrence?.occurrenceId;
    final selectable = _noteRow(
      todo,
      occurrenceId,
      done: r9TodoDone(todo) || r9TodoCancelled(todo),
    );
    return R9TodoRow(
      todo: todo,
      today: today,
      calendars: calendars,
      occurrenceId: occurrenceId,
      occurrenceDue: occurrence == null ? null : r9OccurrenceDue(occurrence),
      occurrenceHasTime: occurrence == null
          ? null
          : r9OccurrenceHasTime(occurrence),
      compact: !context.r9Desktop,
      selectionMode: _selectionMode,
      selected: _selected.contains(todo.id),
      selectable: selectable,
      onSelect: selectable ? () => _toggleSelected(todo.id) : null,
      onLongPress: selectable ? () => _enterSelection(todo.id) : null,
      plannedAt: _plannedAt(
        allocationMap[todo.id],
        occurrenceId: occurrenceId,
        recurring: r9TodoRecurring(todo),
      ),
      onToggle: r9TodoRecurring(todo)
          ? () => _completeSeries(context, ref, todo, group: 'none')
          : () => _toggle(context, ref, todo, null, done: r9TodoDone(todo)),
      onOpen: () => ref
          .read(r9WorkspaceProvider.notifier)
          .openTodo(todo.id, occurrence: occurrenceId),
      onArrange: r9TodoRecurring(todo)
          ? () => _arrangeSeries(context, ref, todo, group: 'none')
          : () => showArrangeSheet(context, ref, todo: todo),
      onDelete: occurrenceId == null
          ? () => _delete(context, ref, todo)
          : () => _skipInstance(context, ref, todo, occurrenceId),
      deleteLabel: occurrenceId != null
          ? r9s.skipThisOccurrence
          : r9TodoRecurring(todo)
          ? r9s.deleteWholeSeries
          : r9s.moveToTrash,
      onPinTop: _pinActions(context, ref, todo, enabled: occurrenceId == null).onPinTop,
      onPinBottom: _pinActions(context, ref, todo, enabled: occurrenceId == null).onPinBottom,
      onUnpin: _pinActions(context, ref, todo, enabled: occurrenceId == null).onUnpin,
      reorderIndex: reorderIndex,
    );
  }

  /// Six Things (Ivy Lee) puts the day's most important work first: priority
  /// descends, then the earliest deadline. The cap itself lives in the group so
  /// the "还有 N 项" fold still reports the real remainder.
  List<Todo> _sixThingsOrder(List<Todo> todos) {
    final ordered = todos.toList()
      ..sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        return (a.dueDate ?? a.createdAt).compareTo(b.dueDate ?? b.createdAt);
      });
    return ordered;
  }

  bool _passFilter(
    Todo todo,
    R9Workspace workspace,
    Map<int, Set<int>> tagMap,
  ) {
    if (workspace.spaceFilter != null &&
        (todo.spaceId ?? personalSpaceSlug) != workspace.spaceFilter) {
      return false;
    }
    if (workspace.calendarFilterId != null &&
        todo.calendarId != workspace.calendarFilterId) {
      return false;
    }
    if (workspace.tagFilterId != null &&
        !(tagMap[todo.id] ?? const <int>{}).contains(workspace.tagFilterId)) {
      return false;
    }
    if (workspace.autonomyFilter != null &&
        normalizeAiAutonomyRead(todo.aiAutonomy) != workspace.autonomyFilter) {
      return false;
    }
    return true;
  }

  Future<void> _pickDate(
    BuildContext context,
    WidgetRef ref,
    DateTime initial,
  ) async {
    final picked = await showR9BrowsePicker(context, initial: initial);
    if (picked != null) {
      ref.read(r9WorkspaceProvider.notifier).setBrowseDate(picked);
    }
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    Todo todo,
    String? occurrenceId, {
    required bool done,
    String? group,
    DateTime? surface,
  }) async {
    // Capture the container and messenger before the first await: the toast
    // outlives this page, and Undo must keep working after a tab switch.
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final recent = container.read(r9RecentDoneProvider.notifier);
    final surfaceDate = r9Day(surface ?? DateTime.now());
    final surfaceGroup = group ?? _groupOf(todo);
    try {
      await container.read(toggleTodoProvider)(
        id: todo.id,
        isCompleted: !done,
        occurrenceId: occurrenceId,
      );
      if (!done) {
        recent.mark(
          todoId: todo.id,
          occurrence: occurrenceId,
          surfaceDate: surfaceDate,
          group: surfaceGroup,
        );
      } else {
        recent.drop(todo.id, occurrenceId);
      }
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(
            done
                ? r9s.markedIncomplete(todo.summary)
                : r9s.completedNamed(todo.summary),
          ),
          action: SnackBarAction(
            label: r9s.undo,
            onPressed: () async {
              try {
                await container.read(toggleTodoProvider)(
                  id: todo.id,
                  isCompleted: done,
                  occurrenceId: occurrenceId,
                  undo: true,
                );
                // A successful Undo removes the in-place row.
                if (done) {
                  recent.mark(
                    todoId: todo.id,
                    occurrence: occurrenceId,
                    surfaceDate: surfaceDate,
                    group: surfaceGroup,
                  );
                } else {
                  recent.drop(todo.id, occurrenceId);
                }
              } catch (error) {
                debugPrint('r9 todo: undo completion failed: $error');
                messenger.showR9SnackBar(
                  SnackBar(content: Text(r9s.completionFailed)),
                );
              }
            },
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 todo: completion failed: $error');
      messenger?.showR9SnackBar(SnackBar(content: Text(r9s.completionFailed)));
    }
  }

  /// A series row has no single completion state: ask which occurrence first.
  Future<void> _completeSeries(
    BuildContext context,
    WidgetRef ref,
    Todo todo, {
    required String group,
  }) async {
    final picked = await showR9OccurrencePicker(context, ref, todo: todo);
    if (picked == null || !context.mounted) return;
    await _toggle(
      context,
      ref,
      todo,
      picked.occurrenceId,
      done: false,
      group: group,
    );
  }

  Future<void> _arrangeSeries(
    BuildContext context,
    WidgetRef ref,
    Todo todo, {
    required String group,
  }) async {
    final picked = await showR9OccurrencePicker(context, ref, todo: todo);
    if (picked == null || !context.mounted) return;
    await showArrangeSheet(
      context,
      ref,
      todo: todo,
      occurrenceId: picked.occurrenceId,
    );
  }

  String _groupOf(Todo todo) {
    if (r9TodoRecurring(todo)) return 'series';
    final due = todo.dueDate;
    if (due == null) return 'none';
    final today = r9Day(DateTime.now());
    if (r9SameDay(due, today)) return 'today';
    if (r9Day(due).isBefore(today)) return 'overdue';
    return 'later';
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Todo todo) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l = R9EditorStrings.of(context);
    final deleteFailed = l.deleteFailed;
    final actionFailed = l.actionFailed;
    try {
      await container.read(deleteTodoProvider)(todo.id);
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(r9s.movedToTrash(todo.summary)),
          action: SnackBarAction(
            label: r9s.undo,
            onPressed: () async {
              try {
                await container.read(restoreTodoProvider)(todo.id);
              } catch (error) {
                debugPrint('r9 todo: undo delete failed: $error');
                messenger.showR9SnackBar(SnackBar(content: Text(actionFailed)));
              }
            },
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 todo: delete failed: $error');
      messenger?.showR9SnackBar(SnackBar(content: Text(deleteFailed)));
    }
  }

  /// A row bound to one occurrence never deletes the series. Skipping writes
  /// the same sparse state Today and Calendar read, and stays undoable.
  Future<void> _skipInstance(
    BuildContext context,
    WidgetRef ref,
    Todo todo,
    String occurrenceId,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final skip = container.read(skipTodoInstanceProvider);
    try {
      await skip(todoId: todo.id, occurrenceId: occurrenceId, skipped: true);
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(r9s.skippedInstance(todo.summary)),
          action: SnackBarAction(
            label: r9s.undo,
            onPressed: () async {
              try {
                await skip(
                  todoId: todo.id,
                  occurrenceId: occurrenceId,
                  skipped: false,
                );
              } catch (error) {
                debugPrint('r9 todo: undo skip failed: $error');
                messenger.showR9SnackBar(
                  SnackBar(content: Text(r9s.skipFailed)),
                );
              }
            },
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 todo: skip instance failed: $error');
      messenger?.showR9SnackBar(SnackBar(content: Text(r9s.skipFailed)));
    }
  }

  /// B13: 今天截止 and 已逾期 are mutually exclusive — a same-day timed due that
  /// already passed is overdue for the rest of its day, not both.
  ///
  /// A series is judged by the instance that actually lands on [today], using
  /// that instance's own nominal type/instant. Completed and skipped instances
  /// are settled, so neither is due today nor overdue.
  bool _isDueToday(
    Todo todo,
    DateTime today,
    Map<String, TaskInstanceState> stateMap,
  ) {
    if (r9TodoRecurring(todo)) {
      final occurrence = r9OccurrenceOn(todo, today);
      if (occurrence == null) return false;
      if (r9InstanceSettled(_stateFor(todo, occurrence, stateMap))) {
        return false;
      }
      final due = r9OccurrenceDue(occurrence);
      if (due == null || !r9SameDay(due, today)) return false;
      if (!r9OccurrenceHasTime(occurrence)) return true;
      return !r9OccurrenceOverdue(occurrence, today);
    }
    final due = todo.dueDate;
    if (due == null || !r9SameDay(due, today)) return false;
    if (r9TodoDone(todo) || r9TodoCancelled(todo)) return false;
    if (!r9TodoHasTime(todo)) return true;
    return !r9DueOverdue(due, today, hasTime: true);
  }

  /// U129: a series is overdue on the day it has a real instance, judged
  /// against that instance's own clock — never the stored anchor.
  bool _isOverdue(
    Todo todo,
    DateTime today,
    Map<String, TaskInstanceState> stateMap,
  ) {
    if (r9TodoRecurring(todo)) {
      final occurrence = r9OccurrenceOn(todo, today);
      if (occurrence == null) return false;
      if (r9InstanceSettled(_stateFor(todo, occurrence, stateMap))) {
        return false;
      }
      return r9OccurrenceOverdue(occurrence, today);
    }
    if (r9TodoDone(todo) || r9TodoCancelled(todo)) return false;
    return r9TodoOverdue(todo, today);
  }

  bool _isDoneToday(
    Todo todo,
    DateTime today,
    Map<String, TaskInstanceState> stateMap,
  ) {
    if (r9TodoRecurring(todo)) {
      final occurrence = r9OccurrenceOn(todo, today);
      if (occurrence == null) return false;
      return r9InstanceCompleted(_stateFor(todo, occurrence, stateMap));
    }
    return r9TodoDone(todo);
  }

  TaskInstanceState? _stateFor(
    Todo todo,
    TodoOccurrence occurrence,
    Map<String, TaskInstanceState> stateMap,
  ) => stateMap[r9TodoOccurrenceKey(todo, occurrence.occurrenceId)];

  /// Pin actions for one row's menu. A pinned row offers only the actions
  /// that change its state: a top pin can move to bottom or unpin; a bottom
  /// pin can move to top or unpin. Recurring instance rows pass
  /// `enabled: false` — a pin is stored on the series row, not one instance.
  ({
    VoidCallback? onPinTop,
    VoidCallback? onPinBottom,
    VoidCallback? onUnpin,
  })
  _pinActions(
    BuildContext context,
    WidgetRef ref,
    Todo todo, {
    required bool enabled,
  }) {
    if (!enabled) {
      return (onPinTop: null, onPinBottom: null, onUnpin: null);
    }
    final pinnedTop = r9TodoPinnedTop(todo);
    final pinnedBottom = r9TodoPinnedBottom(todo);
    return (
      onPinTop: pinnedTop
          ? null
          : () => _setPin(context, ref, todo, TodoPinPosition.top),
      onPinBottom: pinnedBottom
          ? null
          : () => _setPin(context, ref, todo, TodoPinPosition.bottom),
      onUnpin: (pinnedTop || pinnedBottom)
          ? () => _setPin(context, ref, todo, null)
          : null,
    );
  }

  Future<void> _setPin(
    BuildContext context,
    WidgetRef ref,
    Todo todo,
    TodoPinPosition? position,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(setTodoPinProvider)(todo.id, position);
      messenger?.showR9SnackBar(
        SnackBar(
          content: Text(
            switch (position) {
              TodoPinPosition.top => r9s.pinnedToTop,
              TodoPinPosition.bottom => r9s.pinnedToBottom,
              null => r9s.unpinned,
            },
          ),
        ),
      );
    } catch (error) {
      debugPrint('r9 todo pin: write failed: $error');
      messenger?.showR9SnackBar(SnackBar(content: Text(r9s.pinFailed)));
    }
  }

  Future<void> _reorder(
    BuildContext context,
    WidgetRef ref,
    List<Todo> visible,
    int oldIndex,
    int newIndex,
  ) async {
    final ordered = reorderTodoIds(
      visible,
      oldIndex: oldIndex,
      newIndex: newIndex,
    );
    if (ordered.isEmpty) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(reorderTodosProvider)(ordered);
    } catch (error) {
      debugPrint('r9 todo reorder: write failed: $error');
      messenger?.showR9SnackBar(SnackBar(content: Text(r9s.reorderFailed)));
    }
  }

  int _sortDue(Todo a, Todo b, DateTime today) {
    // A series' stored anchor is historical; its row is ordered by the
    // instance on the surface date, exactly like the deadline it prints.
    final da = _rowDue(a, today);
    final db = _rowDue(b, today);
    final byDay = DateTime(
      da.year,
      da.month,
      da.day,
    ).compareTo(DateTime(db.year, db.month, db.day));
    if (byDay != 0) return byDay;
    // A date-only deadline is due at the end of its day, not at midnight.
    final ma = _rowHasTime(a, today) ? da.hour * 60 + da.minute : 23 * 60 + 59;
    final mb = _rowHasTime(b, today) ? db.hour * 60 + db.minute : 23 * 60 + 59;
    final byClock = ma.compareTo(mb);
    return byClock != 0 ? byClock : b.priority.compareTo(a.priority);
  }

  DateTime _rowDue(Todo todo, DateTime today) {
    if (r9TodoRecurring(todo)) {
      final occurrence = r9OccurrenceOn(todo, today);
      final due = occurrence == null ? null : r9OccurrenceDue(occurrence);
      if (due != null) return due;
    }
    return todo.dueDate ?? todo.createdAt;
  }

  bool _rowHasTime(Todo todo, DateTime today) {
    if (r9TodoRecurring(todo)) {
      final occurrence = r9OccurrenceOn(todo, today);
      if (occurrence != null) return r9OccurrenceHasTime(occurrence);
    }
    return r9TodoHasTime(todo);
  }
}

/// The plan an occurrence is actually placed at, printed as `已安排 3/4 09:00`.
/// An instance shows ITS plan, never the series' first (U82). The rule lives in
/// `data.dart` so Today prints the same fact.
DateTime? _plannedAt(
  List<TaskAllocationCalendarItem>? items, {
  String? occurrenceId,
  required bool recurring,
}) => r9PlannedAtFor(items, occurrenceId: occurrenceId, recurring: recurring);

/// The small ghost text button under the day strip: `‹ 上一周`, `远跳`,
/// `下一周 ›`. Mirrors the prototype's `.rail-nav button`.
class _RailNavButton extends StatelessWidget {
  const _RailNavButton({
    required this.label,
    required this.onTap,
    this.icon,
    this.iconAfter = false,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final bool iconAfter;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final text = Text(label, style: R9Type.meta.copyWith(color: ds.muted));
    final glyph = icon == null ? null : Icon(icon, size: 12, color: ds.muted);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!iconAfter && glyph != null) ...[
              glyph,
              const SizedBox(width: 3),
            ],
            text,
            if (iconAfter && glyph != null) ...[
              const SizedBox(width: 3),
              glyph,
            ],
          ],
        ),
      ),
    );
  }
}

class _RailDay extends StatelessWidget {
  const _RailDay({
    required this.day,
    required this.today,
    required this.selected,
    required this.count,
    required this.onTap,
  });

  final DateTime day;
  final DateTime today;
  final bool selected;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final isToday = r9SameDay(day, today);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
      child: AnimatedContainer(
        duration: R9Motion.of(context, R9Motion.fast),
        height: 58,
        decoration: BoxDecoration(
          color: selected ? ds.surface : Colors.transparent,
          border: Border.all(color: selected ? ds.line : Colors.transparent),
          borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
          boxShadow: selected ? R9Shadows.one(context) : null,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              isToday ? r9s.today : r9WeekdayShort(day),
              style: R9Type.micro.copyWith(color: ds.muted),
            ),
            Text(
              '${day.day}',
              style: R9Type.rowTitle.copyWith(
                // `.rd .d` is 14.5 on desktop; the phone's `.m-rail .d` is 16.
                fontSize: context.r9Desktop ? 14.5 : 16,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: isToday ? ds.primary : ds.ink2,
              ),
            ),
            Container(
              width: context.r9Desktop ? 14 : 12,
              height: 3,
              margin: const EdgeInsets.only(top: 1),
              decoration: BoxDecoration(
                color: count > 0
                    ? (selected ? ds.primary : ds.faint)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SpaceFilterChip extends StatelessWidget {
  const _SpaceFilterChip({
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.16) : ds.surface,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? color : ds.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              R9Dot(color: color, size: 7),
              const SizedBox(width: 5),
              Text(
                label,
                style: R9Type.micro.copyWith(
                  fontSize: 11.5,
                  color: selected ? ds.ink : ds.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
