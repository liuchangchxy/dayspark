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

/// Settings · 回收站. Restore is guarded: a missing calendar asks for a live
/// one, and an orphaned subtask can be restored independently.
class R9TrashSettings extends ConsumerStatefulWidget {
  const R9TrashSettings({super.key});

  @override
  ConsumerState<R9TrashSettings> createState() => _R9TrashSettingsState();
}

class _R9TrashSettingsState extends ConsumerState<R9TrashSettings> {
  bool _emptying = false;
  final Set<String> _busyItemKeys = <String>{};

  bool get _anyBusy => _emptying || _busyItemKeys.isNotEmpty;

  String _todoKey(int id) => 'todo:$id';
  String _eventKey(int id) => 'event:$id';

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final deletedTodos = ref.watch(deletedTodosProvider);
    final deletedEvents = ref.watch(deletedEventsProvider);
    final todos = deletedTodos.valueOrNull ?? const [];
    final events = deletedEvents.valueOrNull ?? const [];
    final calendars = ref.watch(calendarsProvider).valueOrNull ?? const [];
    final names = {
      for (final calendar in calendars) calendar.id: calendar.name,
    };
    final empty = todos.isEmpty && events.isEmpty;
    final hasError = deletedTodos.hasError || deletedEvents.hasError;
    final retention = ref.watch(trashRetentionDaysProvider);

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
              onChanged: (value) => _setRetention(ref, value),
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
                  style: R9Type.body.copyWith(color: context.r9.danger),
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
          Row(
            children: [
              Text(
                s.itemsCount(todos.length + events.length),
                style: R9Type.meta.copyWith(color: context.r9.muted),
              ),
              const Spacer(),
              R9Button(
                label: s.emptyTrash,
                variant: R9ButtonVariant.danger,
                small: true,
                onPressed: _anyBusy
                    ? null
                    : () =>
                          _emptyTrash(context, ref, todos.length + events.length),
              ),
            ],
          ),
          if (todos.isNotEmpty) ...[
            R9SectionHead(label: s.statTodos),
            R9SettingsCard(
              children: [
                for (var i = 0; i < todos.length; i++)
                  _TrashRow(
                    key: ValueKey('trash-todo-${todos[i].id}'),
                    title: todos[i].summary,
                    meta: _todoMeta(s, names, todos[i]),
                    missingCalendar: !names.containsKey(todos[i].calendarId),
                    divider: i < todos.length - 1,
                    busy: _emptying ||
                        _busyItemKeys.contains(_todoKey(todos[i].id)),
                    onRestore: () => _runItem(
                      _todoKey(todos[i].id),
                      () => _restoreTodo(context, ref, todos[i]),
                    ),
                    onDelete: () => _runItem(
                      _todoKey(todos[i].id),
                      () => _permanentDelete(
                        context,
                        ref,
                        todos[i].summary,
                        () => ref.read(permanentDeleteTodoProvider)(todos[i].id),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          if (events.isNotEmpty) ...[
            R9SectionHead(label: s.statEvents),
            R9SettingsCard(
              children: [
                for (var i = 0; i < events.length; i++)
                  _TrashRow(
                    key: ValueKey('trash-event-${events[i].id}'),
                    title: events[i].summary,
                    meta: _eventMeta(s, names, events[i]),
                    missingCalendar: !names.containsKey(events[i].calendarId),
                    divider: i < events.length - 1,
                    busy: _emptying ||
                        _busyItemKeys.contains(_eventKey(events[i].id)),
                    onRestore: () => _runItem(
                      _eventKey(events[i].id),
                      () => _restoreEvent(context, ref, events[i]),
                    ),
                    onDelete: () => _runItem(
                      _eventKey(events[i].id),
                      () => _permanentDelete(
                        context,
                        ref,
                        events[i].summary,
                        () => ref.read(hardDeleteEventWithChildrenProvider)(
                          events[i].id,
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

  Future<void> _setRetention(WidgetRef ref, int value) async {
    await ref.read(trashRetentionDaysProvider.notifier).set(value);
    try {
      await ref.read(purgeExpiredTrashProvider)();
    } catch (error) {
      debugPrint('settings: trash retention purge failed: $error');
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
    required this.onRestore,
    required this.onDelete,
  });

  final String title;
  final String meta;
  final bool missingCalendar;
  final bool divider;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        border: divider
            ? Border(bottom: BorderSide(color: ds.lineSoft))
            : null,
      ),
      child: Row(
        children: [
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
      ),
    );
  }
}
