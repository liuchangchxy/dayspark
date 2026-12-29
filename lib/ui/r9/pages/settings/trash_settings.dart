import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/local/database/app_database.dart';
import '../../../../domain/providers/database_provider.dart';
import '../../../../domain/providers/events_provider.dart';
import '../../../../domain/providers/todos_provider.dart';
import '../../../../domain/providers/trash_retention_provider.dart';
import '../../../../domain/utils/default_calendar.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';
import 'settings_undo.dart';

enum _TrashTypeFilter { all, todos, events }

class _TrashLocalStrings {
  const _TrashLocalStrings(this.zh);

  final bool zh;

  static _TrashLocalStrings of(BuildContext context) =>
      _TrashLocalStrings(Localizations.localeOf(context).languageCode == 'zh');

  String get searchHint => zh ? '搜索回收站…' : 'Search trash…';
  String get clearSearch => zh ? '清除搜索' : 'Clear search';
  String get filterAll => zh ? '全部' : 'All';
  String get filterTodos => zh ? '待办' : 'To-dos';
  String get filterEvents => zh ? '日程' : 'Events';
  String get select => zh ? '多选' : 'Select';
  String get doneSelecting => zh ? '完成' : 'Done';
  String get selectAll => zh ? '全选' : 'Select all';
  String get deselectAll => zh ? '取消全选' : 'Deselect all';
  String selectedCount(int n) => zh ? '已选 $n 项' : '$n selected';
  String get batchRestore => zh ? '恢复所选' : 'Restore selected';
  String get batchDelete => zh ? '删除所选' : 'Delete selected';
  String batchRestoreDone(int n) => zh ? '已恢复 $n 项' : 'Restored $n items';
  String batchRestoreWithSkipped(int restored, int skipped) => zh
      ? '已恢复 $restored 项，跳过 $skipped 项（需单独处理）'
      : 'Restored $restored items, skipped $skipped (restore individually)';
  String get batchDeleteTitle => zh ? '永久删除所选条目' : 'Delete selected items';
  String batchDeleteBody(int n) => zh
      ? '确定要永久删除所选的 $n 项吗？此操作无法撤销，并会同步从多端删除。'
      : 'Permanently delete $n selected items? This cannot be undone and removes them across synced devices.';
  String batchDeleteDone(int n) =>
      zh ? '已永久删除 $n 项' : 'Permanently deleted $n items';
  String get retentionConfirmTitle =>
      zh ? '缩短自动清理周期' : 'Shorten auto-clean period';
  String retentionConfirmBody(int days, int count) => zh
      ? '缩短为 $days 天后，将立即永久删除 $count 条已过期记录。此操作无法撤销，并会同步从多端删除。是否继续？'
      : 'Changing auto-clean to $days days will immediately and permanently delete $count expired items. This cannot be undone and removes them across synced devices. Continue?';
  String get retentionConfirmAction => zh ? '确认并清理' : 'Confirm & clean';
  String get noMatchTitle => zh ? '没有匹配的条目' : 'No matching items';
  String get noMatchBody =>
      zh ? '试试更换关键词或切换类型筛选。' : 'Try another keyword or switch the type filter.';
}

/// Settings · 回收站. Restore is guarded: a missing calendar asks for a live
/// one, and an orphaned subtask can be restored independently.
class R9TrashSettings extends ConsumerStatefulWidget {
  const R9TrashSettings({super.key});

  @override
  ConsumerState<R9TrashSettings> createState() => _R9TrashSettingsState();
}

class _R9TrashSettingsState extends ConsumerState<R9TrashSettings> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  _TrashTypeFilter _filter = _TrashTypeFilter.all;
  bool _selecting = false;
  final Set<String> _selectedKeys = <String>{};
  bool _emptying = false;
  final Set<String> _busyItemKeys = <String>{};

  bool get _anyBusy => _emptying || _busyItemKeys.isNotEmpty;

  String _todoKey(int id) => 'todo:$id';
  String _eventKey(int id) => 'event:$id';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleSelected(String key) {
    setState(() {
      if (!_selectedKeys.add(key)) {
        _selectedKeys.remove(key);
      }
    });
  }

  bool _matchesTodo(Todo todo, Map<int, String> names, String query) {
    if (query.isEmpty) return true;
    return todo.summary.toLowerCase().contains(query) ||
        (todo.description?.toLowerCase().contains(query) ?? false) ||
        (names[todo.calendarId]?.toLowerCase().contains(query) ?? false);
  }

  bool _matchesEvent(Event event, Map<int, String> names, String query) {
    if (query.isEmpty) return true;
    return event.summary.toLowerCase().contains(query) ||
        (event.description?.toLowerCase().contains(query) ?? false) ||
        (names[event.calendarId]?.toLowerCase().contains(query) ?? false);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final ls = _TrashLocalStrings.of(context);
    final ds = context.r9;
    final deletedTodos = ref.watch(deletedTodosProvider);
    final deletedEvents = ref.watch(deletedEventsProvider);
    final todos = deletedTodos.valueOrNull ?? const <Todo>[];
    final events = deletedEvents.valueOrNull ?? const <Event>[];
    final calendars = ref.watch(calendarsProvider).valueOrNull ?? const [];
    final names = {
      for (final calendar in calendars) calendar.id: calendar.name,
    };
    final empty = todos.isEmpty && events.isEmpty;
    final hasError = deletedTodos.hasError || deletedEvents.hasError;
    final retention = ref.watch(trashRetentionDaysProvider);
    final query = _searchQuery.trim().toLowerCase();
    final filteredTodos = _filter == _TrashTypeFilter.events
        ? const <Todo>[]
        : todos.where((t) => _matchesTodo(t, names, query)).toList();
    final filteredEvents = _filter == _TrashTypeFilter.todos
        ? const <Event>[]
        : events.where((e) => _matchesEvent(e, names, query)).toList();
    final visibleKeys = <String>{
      for (final t in filteredTodos) _todoKey(t.id),
      for (final e in filteredEvents) _eventKey(e.id),
    };
    final selectedVisibleTodos = [
      for (final t in filteredTodos)
        if (_selectedKeys.contains(_todoKey(t.id))) t,
    ];
    final selectedVisibleEvents = [
      for (final e in filteredEvents)
        if (_selectedKeys.contains(_eventKey(e.id))) e,
    ];
    final selectedCount =
        selectedVisibleTodos.length + selectedVisibleEvents.length;
    final allVisibleSelected =
        visibleKeys.isNotEmpty && selectedCount == visibleKeys.length;

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.trashTitle, intro: s.trashIntro),
        R9SettingsCard(
          children: [
            _TrashRetentionRow(
              label: s.trashRetention,
              description: s.trashRetentionDesc,
              daysLabel: s.trashRetentionDays,
              neverLabel: s.trashRetentionNever,
              value: retention,
              onChanged: (value) => _setRetention(context, ref, value),
            ),
          ],
        ),
        R9SettingsNote(s.trashRetentionNote),
        if (hasError)
          Row(
            children: [
              Expanded(
                child: Text(
                  s.error,
                  style: R9Type.body.copyWith(color: ds.danger),
                ),
              ),
              R9Button(
                label: s.retry,
                variant: R9ButtonVariant.ghost,
                small: true,
                onPressed: () {
                  ref.invalidate(deletedTodosProvider);
                  ref.invalidate(deletedEventsProvider);
                },
              ),
            ],
          )
        else if (empty)
          R9EmptyState(title: s.trashEmptyTitle, body: s.trashEmptyHint)
        else ...[
          const SizedBox(height: 12),
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: ds.surface,
              borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
              border: Border.all(color: ds.line),
            ),
            child: Row(
              children: [
                Icon(Icons.search, size: 16, color: ds.faint),
                const SizedBox(width: 6),
                Expanded(
                  child: TextField(
                    key: const ValueKey('trash:search'),
                    controller: _searchController,
                    style: R9Type.body.copyWith(fontSize: 13, color: ds.ink),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: ls.searchHint,
                      hintStyle: R9Type.body.copyWith(
                        fontSize: 13,
                        color: ds.faint,
                      ),
                    ),
                    onChanged: (value) => setState(() => _searchQuery = value),
                  ),
                ),
                if (_searchQuery.isNotEmpty)
                  R9IconButton(
                    key: const ValueKey('trash:search-clear'),
                    icon: Icons.close,
                    iconSize: 15,
                    size: 28,
                    tooltip: ls.clearSearch,
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              R9Segmented<_TrashTypeFilter>(
                key: const ValueKey('trash:filter'),
                mini: true,
                value: _filter,
                onChanged: (value) => setState(() => _filter = value),
                options: [
                  R9SegmentedOption(_TrashTypeFilter.all, ls.filterAll),
                  R9SegmentedOption(_TrashTypeFilter.todos, ls.filterTodos),
                  R9SegmentedOption(_TrashTypeFilter.events, ls.filterEvents),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    s.itemsCount(filteredTodos.length + filteredEvents.length),
                    style: R9Type.meta.copyWith(color: ds.muted),
                  ),
                  const SizedBox(width: 8),
                  R9Button(
                    key: const ValueKey('trash:select-toggle'),
                    label: _selecting ? ls.doneSelecting : ls.select,
                    variant: R9ButtonVariant.ghost,
                    small: true,
                    onPressed: _anyBusy
                        ? null
                        : () => setState(() {
                            _selecting = !_selecting;
                            if (!_selecting) _selectedKeys.clear();
                          }),
                  ),
                  const SizedBox(width: 4),
                  R9Button(
                    key: const ValueKey('trash:empty'),
                    label: s.emptyTrash,
                    variant: R9ButtonVariant.danger,
                    small: true,
                    onPressed: _anyBusy
                        ? null
                        : () => _emptyTrash(
                            context,
                            ref,
                            todos.length + events.length,
                          ),
                  ),
                ],
              ),
            ],
          ),
          if (_selecting) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: ds.surface,
                borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                border: Border.all(color: ds.line),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        ls.selectedCount(selectedCount),
                        style: R9Type.meta.copyWith(color: ds.ink),
                      ),
                      const SizedBox(width: 8),
                      R9Button(
                        key: const ValueKey('trash:select-all'),
                        label: allVisibleSelected
                            ? ls.deselectAll
                            : ls.selectAll,
                        variant: R9ButtonVariant.ghost,
                        small: true,
                        onPressed: visibleKeys.isEmpty || _anyBusy
                            ? null
                            : () => setState(() {
                                if (allVisibleSelected) {
                                  _selectedKeys.removeAll(visibleKeys);
                                } else {
                                  _selectedKeys.addAll(visibleKeys);
                                }
                              }),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      R9Button(
                        key: const ValueKey('trash:batch-restore'),
                        label: ls.batchRestore,
                        small: true,
                        onPressed: selectedCount == 0 || _anyBusy
                            ? null
                            : () => _batchRestore(
                                context,
                                ref,
                                selectedVisibleTodos,
                                selectedVisibleEvents,
                              ),
                      ),
                      const SizedBox(width: 6),
                      R9Button(
                        key: const ValueKey('trash:batch-delete'),
                        label: ls.batchDelete,
                        variant: R9ButtonVariant.danger,
                        small: true,
                        onPressed: selectedCount == 0 || _anyBusy
                            ? null
                            : () => _batchPermanentDelete(
                                context,
                                ref,
                                selectedVisibleTodos,
                                selectedVisibleEvents,
                              ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (filteredTodos.isEmpty && filteredEvents.isEmpty)
            R9EmptyState(
              title: ls.noMatchTitle,
              body: ls.noMatchBody,
              compact: true,
            ),
          if (filteredTodos.isNotEmpty) ...[
            R9SectionHead(label: s.statTodos),
            R9SettingsCard(
              children: [
                for (var i = 0; i < filteredTodos.length; i++)
                  _TrashRow(
                    key: ValueKey('trash-todo-${filteredTodos[i].id}'),
                    title: filteredTodos[i].summary,
                    meta: _todoMeta(s, names, filteredTodos[i]),
                    missingCalendar: !names.containsKey(
                      filteredTodos[i].calendarId,
                    ),
                    divider: i < filteredTodos.length - 1,
                    busy: _emptying ||
                        _busyItemKeys.contains(_todoKey(filteredTodos[i].id)),
                    selecting: _selecting,
                    selected: _selectedKeys.contains(
                      _todoKey(filteredTodos[i].id),
                    ),
                    onToggleSelect: () =>
                        _toggleSelected(_todoKey(filteredTodos[i].id)),
                    onRestore: () => _runItem(
                      _todoKey(filteredTodos[i].id),
                      () => _restoreTodo(context, ref, filteredTodos[i]),
                    ),
                    onDelete: () => _runItem(
                      _todoKey(filteredTodos[i].id),
                      () => _permanentDelete(
                        context,
                        ref,
                        filteredTodos[i].summary,
                        () => ref.read(permanentDeleteTodoProvider)(
                          filteredTodos[i].id,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (filteredEvents.isNotEmpty) ...[
            R9SectionHead(label: s.statEvents),
            R9SettingsCard(
              children: [
                for (var i = 0; i < filteredEvents.length; i++)
                  _TrashRow(
                    key: ValueKey('trash-event-${filteredEvents[i].id}'),
                    title: filteredEvents[i].summary,
                    meta: _eventMeta(s, names, filteredEvents[i]),
                    missingCalendar: !names.containsKey(
                      filteredEvents[i].calendarId,
                    ),
                    divider: i < filteredEvents.length - 1,
                    busy: _emptying ||
                        _busyItemKeys.contains(_eventKey(filteredEvents[i].id)),
                    selecting: _selecting,
                    selected: _selectedKeys.contains(
                      _eventKey(filteredEvents[i].id),
                    ),
                    onToggleSelect: () =>
                        _toggleSelected(_eventKey(filteredEvents[i].id)),
                    onRestore: () => _runItem(
                      _eventKey(filteredEvents[i].id),
                      () => _restoreEvent(context, ref, filteredEvents[i]),
                    ),
                    onDelete: () => _runItem(
                      _eventKey(filteredEvents[i].id),
                      () => _permanentDelete(
                        context,
                        ref,
                        filteredEvents[i].summary,
                        () => ref.read(hardDeleteEventWithChildrenProvider)(
                          filteredEvents[i].id,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ],
    );
  }

  Future<void> _runItem(String key, Future<void> Function() action) async {
    if (_emptying || _busyItemKeys.contains(key)) return;
    setState(() => _busyItemKeys.add(key));
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busyItemKeys.remove(key));
    }
  }

  Future<void> _setRetention(
    BuildContext context,
    WidgetRef ref,
    int value,
  ) async {
    final current = ref.read(trashRetentionDaysProvider);
    if (value == current) return;
    final shortening = value > 0 && (current == 0 || value < current);
    if (shortening) {
      final db = ref.read(databaseProvider);
      final cutoff = DateTime.now().subtract(Duration(days: value));
      final expiredTodos = await (db.select(db.todos)
            ..where(
              (t) =>
                  t.deletedAt.isNotNull() &
                  t.deletedAt.isSmallerThanValue(cutoff),
            ))
          .get();
      final expiredEvents = await (db.select(db.events)
            ..where(
              (e) =>
                  e.deletedAt.isNotNull() &
                  e.deletedAt.isSmallerThanValue(cutoff),
            ))
          .get();
      final affected = expiredTodos.length + expiredEvents.length;
      if (affected > 0) {
        if (!context.mounted) return;
        final ls = _TrashLocalStrings.of(context);
        final confirmed = await r9Confirm(
          context,
          title: ls.retentionConfirmTitle,
          body: ls.retentionConfirmBody(value, affected),
          confirmLabel: ls.retentionConfirmAction,
          danger: true,
        );
        if (!confirmed) return;
      }
    }
    await ref.read(trashRetentionDaysProvider.notifier).set(value);
    if (value > 0) {
      try {
        await ref.read(purgeExpiredTrashProvider)();
      } catch (error) {
        debugPrint('settings: trash retention purge failed: $error');
      }
    }
  }

  Future<void> _batchRestore(
    BuildContext context,
    WidgetRef ref,
    List<Todo> selectedTodos,
    List<Event> selectedEvents,
  ) async {
    if (_anyBusy) return;
    final ls = _TrashLocalStrings.of(context);
    final calendars = ref.read(calendarsProvider).valueOrNull ?? const [];
    final liveCalendarIds = {for (final c in calendars) c.id};
    final liveTodos =
        ref.read(r9SettingsLiveTodosProvider).valueOrNull ?? const <Todo>[];
    final liveTodoIds = {for (final t in liveTodos) t.id};
    var restored = 0;
    var skipped = 0;
    setState(() => _emptying = true);
    try {
      for (final todo in selectedTodos) {
        final missingCalendar = !liveCalendarIds.contains(todo.calendarId);
        final missingParent =
            todo.parentId != null && !liveTodoIds.contains(todo.parentId);
        if (missingCalendar || missingParent) {
          skipped++;
          continue;
        }
        await ref.read(restoreTodoProvider)(todo.id);
        liveTodoIds.add(todo.id);
        restored++;
      }
      for (final event in selectedEvents) {
        if (!liveCalendarIds.contains(event.calendarId)) {
          skipped++;
          continue;
        }
        await ref.read(restoreEventProvider)(event.id);
        restored++;
      }
      if (mounted) {
        setState(() {
          _selectedKeys.clear();
          _selecting = false;
        });
      }
      if (context.mounted) {
        r9Toast(
          context,
          skipped > 0
              ? ls.batchRestoreWithSkipped(restored, skipped)
              : ls.batchRestoreDone(restored),
        );
      }
    } catch (error) {
      debugPrint('settings: batch restore failed: $error');
      if (context.mounted) r9Toast(context, context.r9s.error);
    } finally {
      if (mounted) setState(() => _emptying = false);
    }
  }

  Future<void> _batchPermanentDelete(
    BuildContext context,
    WidgetRef ref,
    List<Todo> selectedTodos,
    List<Event> selectedEvents,
  ) async {
    final total = selectedTodos.length + selectedEvents.length;
    if (total == 0 || _anyBusy) return;
    final ls = _TrashLocalStrings.of(context);
    setState(() => _emptying = true);
    try {
      final confirmed = await r9Confirm(
        context,
        title: ls.batchDeleteTitle,
        body: ls.batchDeleteBody(total),
        confirmLabel: ls.batchDelete,
        danger: true,
      );
      if (!confirmed || !mounted) return;
      for (final todo in selectedTodos) {
        await ref.read(permanentDeleteTodoProvider)(todo.id);
      }
      for (final event in selectedEvents) {
        await ref.read(hardDeleteEventWithChildrenProvider)(event.id);
      }
      if (mounted) {
        setState(() {
          _selectedKeys.clear();
          _selecting = false;
        });
      }
      if (context.mounted) r9Toast(context, ls.batchDeleteDone(total));
    } catch (error) {
      debugPrint('settings: batch permanent delete failed: $error');
      if (context.mounted) r9Toast(context, context.r9s.error);
    } finally {
      if (mounted) setState(() => _emptying = false);
    }
  }

  String _todoMeta(R9SettingsStrings s, Map<int, String> names, Todo todo) {
    final parts = <String>[
      names[todo.calendarId] ?? s.calendarGone,
      if (todo.deletedAt != null) s.deletedOn(s.shortDate(todo.deletedAt!)),
    ];
    return parts.join(' · ');
  }

  String _eventMeta(R9SettingsStrings s, Map<int, String> names, Event event) {
    final parts = <String>[
      names[event.calendarId] ?? s.calendarGone,
      s.shortDateTime(event.startDt),
      if (event.deletedAt != null) s.deletedOn(s.shortDate(event.deletedAt!)),
    ];
    return parts.join(' · ');
  }

  Future<bool> _restoreTodo(
    BuildContext context,
    WidgetRef ref,
    Todo todo,
  ) async {
    final s = context.r9s;
    final live = ref.read(r9SettingsLiveTodosProvider).valueOrNull ?? const [];
    final deleted = ref.read(deletedTodosProvider).valueOrNull ?? const [];
    var detach = false;

    if (todo.parentId != null && !live.any((row) => row.id == todo.parentId)) {
      Todo? parent;
      for (final row in deleted) {
        if (row.id == todo.parentId) {
          parent = row;
          break;
        }
      }
      final choice = await showR9SettingsSheet<String>(
        context,
        title: parent != null ? s.parentInTrash : s.parentGone,
        children: [
          if (parent != null)
            R9SettingsTaskCard(
              icon: Icons.subdirectory_arrow_right,
              title: s.restore,
              description: s.parentInTrash,
              onTap: () => Navigator.of(context).pop('parent'),
            ),
          if (parent != null) const SizedBox(height: 8),
          R9SettingsTaskCard(
            icon: Icons.link_off,
            title: s.restoreAsIndependent,
            description: s.parentGone,
            onTap: () => Navigator.of(context).pop('detach'),
          ),
        ],
        footer: [
          R9Button(
            label: s.cancel,
            variant: R9ButtonVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
      if (choice == null || !context.mounted) return false;
      if (choice == 'parent' && parent != null) {
        final parentKey = _todoKey(parent.id);
        final parentAdded = _busyItemKeys.add(parentKey);
        if (parentAdded && mounted) setState(() {});
        bool parentRestored;
        try {
          parentRestored = await _restoreTodo(context, ref, parent);
        } finally {
          if (parentAdded && mounted) {
            setState(() => _busyItemKeys.remove(parentKey));
          }
        }
        if (!parentRestored || !context.mounted) return false;
      } else if (choice == 'detach') {
        detach = true;
      }
    }

    try {
      final calendars = ref.read(calendarsProvider).valueOrNull ?? const [];
      var calendarId = todo.calendarId;
      if (!calendars.any((calendar) => calendar.id == calendarId)) {
        final picked = await r9PickCalendar(
          context,
          title: s.chooseCalendar,
          calendars: calendars,
          selectedId: resolveDefaultCalendar(calendars)?.id,
          showNote: true,
          note: s.chooseRestoreCalendar,
        );
        if (picked == null || !context.mounted) return false;
        calendarId = picked;
        await ref.read(updateTodoProvider)(
          todo.id,
          TodosCompanion(calendarId: Value(calendarId)),
        );
      }
      if (detach) {
        await ref.read(updateTodoProvider)(
          todo.id,
          const TodosCompanion(parentId: Value<int?>(null)),
        );
      }
      await ref.read(restoreTodoProvider)(todo.id);
      if (!context.mounted) return true;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final ds = context.r9;
      final restoreRef = r9CapturedContainer(context);
      if (messenger != null) {
        r9UndoToastOn(
          messenger,
          ds,
          s,
          s.restored(todo.summary),
          success: s.undoDone,
          undo: () async {
            final live =
                restoreRef.read(r9SettingsLiveTodosProvider).valueOrNull ??
                const <Todo>[];
            final row = live.where((r) => r.id == todo.id).firstOrNull;
            if (row == null) {
              return s.undoRestoreAgainDeleted(todo.summary);
            }
            // New work since the restore makes re-deleting unsafe.
            if (row.description != todo.description ||
                row.status != todo.status ||
                row.summary != todo.summary) {
              return s.undoRestoredIncomplete(todo.summary);
            }
            final db = restoreRef.read(databaseProvider);
            final children = await (db.select(
              db.todos,
            )..where((t) => t.parentId.equals(todo.id))).get();
            if (children.isNotEmpty) {
              return s.undoRestoredIncomplete(todo.summary);
            }
            try {
              await restoreRef.read(deleteTodoProvider)(todo.id);
              return null;
            } catch (error) {
              return s.undoFailed('$error');
            }
          },
        );
      }
      return true;
    } catch (error) {
      debugPrint('settings: restore todo failed: $error');
      if (context.mounted) r9Toast(context, s.error);
      return false;
    }
  }

  Future<void> _restoreEvent(
    BuildContext context,
    WidgetRef ref,
    Event event,
  ) async {
    final s = context.r9s;
    try {
      final calendars = ref.read(calendarsProvider).valueOrNull ?? const [];
      var calendarId = event.calendarId;
      if (!calendars.any((calendar) => calendar.id == calendarId)) {
        final picked = await r9PickCalendar(
          context,
          title: s.chooseCalendar,
          calendars: calendars,
          selectedId: resolveDefaultCalendar(calendars)?.id,
          showNote: true,
          note: s.chooseRestoreCalendar,
        );
        if (picked == null || !context.mounted) return;
        calendarId = picked;
        await ref.read(updateEventProvider)(
          event.id,
          EventsCompanion(calendarId: Value(calendarId)),
        );
      }
      await ref.read(restoreEventProvider)(event.id);
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final ds = context.r9;
      final restoreRef = r9CapturedContainer(context);
      if (messenger == null) return;
      r9UndoToastOn(
        messenger,
        ds,
        s,
        s.restored(event.summary),
        success: s.undoDone,
        undo: () async {
          final live =
              restoreRef.read(r9SettingsLiveEventsProvider).valueOrNull ??
              const <Event>[];
          final row = live.where((r) => r.id == event.id).firstOrNull;
          if (row == null) return s.undoRestoreAgainDeleted(event.summary);
          if (row.summary != event.summary ||
              row.startDt != event.startDt ||
              row.endDt != event.endDt) {
            return s.undoRestoredIncomplete(event.summary);
          }
          try {
            await restoreRef.read(deleteEventProvider)(event.id);
            return null;
          } catch (error) {
            return s.undoFailed('$error');
          }
        },
      );
    } catch (error) {
      debugPrint('settings: restore event failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    }
  }

  Future<void> _permanentDelete(
    BuildContext context,
    WidgetRef ref,
    String title,
    Future<void> Function() delete,
  ) async {
    final s = context.r9s;
    final confirmed = await r9Confirm(
      context,
      title: s.permanentDelete,
      body: s.confirmPermanentDelete(title),
      confirmLabel: s.permanentDelete,
      danger: true,
    );
    if (!confirmed) return;
    try {
      await delete();
      if (context.mounted) r9Toast(context, s.permanentlyDeleted(title));
    } catch (error) {
      debugPrint('settings: permanent delete failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    }
  }

  Future<void> _emptyTrash(
    BuildContext context,
    WidgetRef ref,
    int count,
  ) async {
    if (_anyBusy) return;
    final s = context.r9s;
    setState(() => _emptying = true);
    try {
      final confirmed = await r9Confirm(
        context,
        title: s.emptyTrash,
        body: s.confirmEmptyTrash(count),
        confirmLabel: s.emptyTrash,
        danger: true,
      );
      if (!confirmed || !mounted) return;
      await ref.read(emptyTrashProvider)();
      await ref.read(emptyEventTrashProvider)();
      if (context.mounted) r9Toast(context, s.trashEmptied);
    } catch (error) {
      debugPrint('settings: empty trash failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    } finally {
      if (mounted) setState(() => _emptying = false);
    }
  }
}

class _TrashRetentionRow extends StatelessWidget {
  const _TrashRetentionRow({
    required this.label,
    required this.description,
    required this.daysLabel,
    required this.neverLabel,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String Function(int days) daysLabel;
  final String neverLabel;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: R9Type.fieldLabel.copyWith(fontSize: 13, color: ds.ink)),
          const SizedBox(height: 2),
          Text(description, style: R9Type.meta.copyWith(color: ds.muted)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              R9Segmented<int>(
                key: const ValueKey('settings:trash-retention'),
                mini: true,
                value: value,
                onChanged: onChanged,
                options: [
                  for (final days in kTrashRetentionChoices)
                    if (days > 0)
                      R9SegmentedOption(days, daysLabel(days))
                    else
                      R9SegmentedOption(0, neverLabel),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TrashRow extends StatelessWidget {
  const _TrashRow({
    super.key,
    required this.title,
    required this.meta,
    required this.missingCalendar,
    required this.divider,
    required this.busy,
    required this.selecting,
    required this.selected,
    required this.onToggleSelect,
    required this.onRestore,
    required this.onDelete,
  });

  final String title;
  final String meta;
  final bool missingCalendar;
  final bool divider;
  final bool busy;
  final bool selecting;
  final bool selected;
  final VoidCallback onToggleSelect;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    final row = Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: EdgeInsets.fromLTRB(selecting ? 6 : 12, 8, 6, 8),
      decoration: BoxDecoration(
        color: selected ? ds.surface2 : null,
        border: divider
            ? Border(bottom: BorderSide(color: ds.lineSoft))
            : null,
      ),
      child: Row(
        children: [
          if (selecting) ...[
            Checkbox(
              value: selected,
              onChanged: busy ? null : (_) => onToggleSelect(),
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 4),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.fieldValue.copyWith(
                    fontSize: 13.5,
                    color: ds.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  meta,
                  style: R9Type.micro.copyWith(
                    color: missingCalendar ? ds.warn : ds.muted,
                  ),
                ),
              ],
            ),
          ),
          if (!selecting) ...[
            const SizedBox(width: 8),
            R9Button(
              label: s.restore,
              small: true,
              onPressed: busy ? null : onRestore,
            ),
            R9IconButton(
              icon: Icons.delete_outline,
              iconSize: 16,
              tooltip: s.permanentDelete,
              onPressed: busy ? null : onDelete,
            ),
          ],
        ],
      ),
    );
    if (!selecting) return row;
    return InkWell(
      onTap: busy ? null : onToggleSelect,
      child: row,
    );
  }
}
