import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/writers/agent_run_writer.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

final class TodoWriter {
  const TodoWriter._();

  static Future<void> updateTodo(
    AppDatabase db,
    RecordScope tx,
    int id,
    TodosCompanion data, {
    RecurrenceSpec? recurrenceSpec,
    bool replaceRecurrence = false,
  }) async {
    final existing = await _row(db, id);
    if (existing == null) throw StateError('Todo $id does not exist.');
    final nextSpace = data.spaceId.present
        ? _normalizedSpace(data.spaceId.value)
        : _normalizedSpace(existing.spaceId);
    final oldSpace = _normalizedSpace(existing.spaceId);
    if (data.parentId.present && data.parentId.value != null) {
      final nextParentId = data.parentId.value!;
      if (nextParentId == id) {
        throw ArgumentError('A todo cannot be its own parent.');
      }
      if (await _hasAncestor(db, nextParentId, id)) {
        throw ArgumentError(
          'A todo cannot be moved under its own descendant.',
        );
      }
      final nextParent = await _activeRow(db, nextParentId);
      if (nextParent != null &&
          _normalizedSpace(nextParent.spaceId) != nextSpace) {
        throw ArgumentError(
          "A subtask must stay in its parent's space.",
        );
      }
    }
    if (data.spaceId.present && nextSpace != oldSpace) {
      if (!data.parentId.present && existing.parentId != null) {
        final parent = await _activeRow(db, existing.parentId!);
        if (parent != null &&
            _normalizedSpace(parent.spaceId) != nextSpace) {
          throw ArgumentError(
            "A subtask must stay in its parent's space.",
          );
        }
      }
      final children = await _activeChildren(db, id);
      for (final child in children) {
        if (_normalizedSpace(child.spaceId) != nextSpace) {
          throw ArgumentError(
            "A todo's space must match its children's space.",
          );
        }
      }
    }
    if (existing.rrule != null &&
        data.status.present &&
        data.status.value == 'COMPLETED') {
      throw StateError(
        'Recurring Todo completion requires an explicit occurrenceId.',
      );
    }
    final start = data.startDate.present
        ? data.startDate.value
        : existing.startDate;
    final due = data.dueDate.present ? data.dueDate.value : existing.dueDate;
    if (start != null && due != null && start.isAfter(due)) {
      throw ArgumentError('startDate cannot be after dueDate');
    }
    final recurrence = TodoRecurrence.fromTodo(existing);
    final touchesChangedProjection =
        (data.rrule.present && data.rrule.value != existing.rrule) ||
        (data.startDate.present &&
            data.startDate.value != existing.startDate) ||
        (data.dueDate.present && data.dueDate.value != existing.dueDate);
    if (recurrenceSpec != null && !replaceRecurrence) {
      throw ArgumentError('recurrenceSpec requires replaceRecurrence=true.');
    }
    if (!replaceRecurrence &&
        touchesChangedProjection &&
        recurrence.spec != null) {
      throw StateError(
        'Recurring Todo fields must be updated as one RecurrenceSpec.',
      );
    }
    if (!replaceRecurrence &&
        touchesChangedProjection &&
        recurrence.isUnknownLegacy) {
      throw StateError(
        'Unknown legacy recurrence must be confirmed before editing recurrence fields.',
      );
    }
    if (!replaceRecurrence &&
        data.rrule.present &&
        data.rrule.value != existing.rrule) {
      throw StateError('RRULE changes require a complete RecurrenceSpec.');
    }
    final unchanged =
        recurrence.spec == null &&
        recurrenceSpec == null &&
        recurrence.legacyState == null;
    final sameSpec =
        recurrence.spec != null &&
        recurrenceSpec != null &&
        _sameSpec(recurrence.spec!, recurrenceSpec);
    final nextRevision = (unchanged || sameSpec)
        ? recurrence.revision
        : recurrence.revision + 1;
    final effective = replaceRecurrence
        ? _withRecurrence(data, recurrenceSpec, revision: nextRevision)
        : data;
    // Any other edit ends the undo window for this completion: the user has
    // changed the todo since, so "undo the completion" would no longer be an
    // undo of the last thing they did.
    final closesUndoWindow = !data.completionReversibleUntil.present;
    final statusBecomesTerminal =
        data.status.present &&
        (data.status.value == 'COMPLETED' || data.status.value == 'CANCELLED');
    final clearsOrphanLease = statusBecomesTerminal && _hasLease(existing);
    final effectiveNow = DateTime.now().toUtc();
    final effectiveWithWindow =
        (closesUndoWindow && existing.completionReversibleUntil != null
                ? effective.copyWith(
                    completionReversibleUntil: const Value(null),
                  )
                : effective)
            .copyWith(
              lastModifiedBy: effective.lastModifiedBy.present
                  ? effective.lastModifiedBy
                  : const Value('human'),
            );
    await (db.update(
      db.todos,
    )..where((t) => t.id.equals(id))).write(effectiveWithWindow);
    if (clearsOrphanLease) {
      await _clearOrphanLeaseAndSettleRuns(
        db,
        tx,
        existing,
        now: effectiveNow,
        outcomeNotes: data.status.value == 'CANCELLED'
            ? 'force released on task cancellation'
            : 'force released on task completion',
      );
    }
    await ReminderWriter.shiftForReferenceChange(
      db,
      parentType: 'todo',
      parentId: id,
      previous: existing.dueDate,
      next: due,
    );
    await _invalidateAllocationsAfterCompletion(db, tx, id);
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    tx.applied(RecordType.todo, id, previousReference: existing.dueDate);
  }

  static Future<int> create(
    AppDatabase db,
    RecordScope tx,
    TodosCompanion data, {
    RecurrenceSpec? recurrenceSpec,
  }) async {
    final start = data.startDate.present ? data.startDate.value : null;
    final due = data.dueDate.present ? data.dueDate.value : null;
    if (start != null && due != null && start.isAfter(due)) {
      throw ArgumentError('startDate cannot be after dueDate');
    }
    if (data.rrule.present &&
        data.rrule.value != null &&
        recurrenceSpec == null) {
      throw StateError(
        'Recurring Todo creation requires a complete RecurrenceSpec.',
      );
    }
    String? inheritedSpace;
    if (data.parentId.present && data.parentId.value != null) {
      final parent = await _activeRow(db, data.parentId.value!);
      if (parent != null) {
        inheritedSpace = _normalizedSpace(parent.spaceId);
        if (data.spaceId.present &&
            _normalizedSpace(data.spaceId.value) != inheritedSpace) {
          throw ArgumentError(
            "A subtask must stay in its parent's space.",
          );
        }
      }
    }
    final requestedSpace = data.spaceId.present
        ? _normalizedSpace(data.spaceId.value)
        : (inheritedSpace ?? personalSpaceSlug);
    final normalized = data.copyWith(
      spaceId: Value(requestedSpace),
      createdBy: data.createdBy.present ? data.createdBy : const Value('human'),
      lastModifiedBy: data.lastModifiedBy.present
          ? data.lastModifiedBy
          : const Value('human'),
    );
    final id = await db
        .into(db.todos)
        .insert(
          recurrenceSpec == null
              ? normalized
              : _withRecurrence(normalized, recurrenceSpec, revision: 1),
        );
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    tx.applied(RecordType.todo, id);
    return id;
  }

  static TodosCompanion _withRecurrence(
    TodosCompanion data,
    RecurrenceSpec? spec, {
    required int revision,
  }) {
    final recurrence = spec == null
        ? TodoRecurrence.none(revision: revision)
        : TodoRecurrence.known(spec, revision: revision);
    final fields = recurrence.toCompanion();
    return data.copyWith(
      rrule: fields.rrule,
      recurrenceAnchorSource: fields.recurrenceAnchorSource,
      recurrenceValueType: fields.recurrenceValueType,
      recurrenceAnchorValue: fields.recurrenceAnchorValue,
      recurrenceTimeZone: fields.recurrenceTimeZone,
      recurrenceRule: fields.recurrenceRule,
      recurrenceLegacyState: fields.recurrenceLegacyState,
      recurrenceRevision: fields.recurrenceRevision,
    );
  }

  static bool _sameSpec(RecurrenceSpec left, RecurrenceSpec right) =>
      left.anchor.source == right.anchor.source &&
      left.anchor.valueType == right.anchor.valueType &&
      left.anchor.value.canonical == right.anchor.value.canonical &&
      left.timeZone == right.timeZone &&
      left.rule.canonical == right.rule.canonical;

  // ICS 导入用：upsert by icsUid if present, insert otherwise; enqueue outbox (DS-005, DS-007).
  static Future<int> importRow(
    AppDatabase db,
    RecordScope tx,
    TodosCompanion data, {
    RecurrenceSpec? recurrenceSpec,
    LegacyRecurrenceEvidence? recurrenceEvidence,
  }) async {
    final legacyRecurring = data.rrule.present && data.rrule.value != null;
    final TodosCompanion importData;
    if (recurrenceSpec != null) {
      importData = _withRecurrence(data, recurrenceSpec, revision: 1);
    } else if (legacyRecurring) {
      importData = data.copyWith(
        recurrenceLegacyState: const Value('unknownLegacy'),
        recurrenceRevision: const Value(0),
        recurrenceEvidence: Value(recurrenceEvidence?.encode()),
      );
    } else {
      importData = data;
    }
    final uid = data.icsUid.present ? data.icsUid.value : null;
    if (uid != null && uid.isNotEmpty) {
      final existing = await (db.select(
        db.todos,
      )..where((t) => t.icsUid.equals(uid))).getSingleOrNull();
      if (existing != null) {
        await (db.update(
          db.todos,
        )..where((t) => t.id.equals(existing.id))).write(
          importData.copyWith(
            id: Value(existing.id),
            updatedAt: Value(DateTime.now()),
          ),
        );
        await ReminderWriter.shiftForReferenceChange(
          db,
          parentType: 'todo',
          parentId: existing.id,
          previous: existing.dueDate,
          next: importData.dueDate.present
              ? importData.dueDate.value
              : existing.dueDate,
        );
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, existing.id);
        tx.applied(RecordType.todo, existing.id);
        return existing.id;
      }
    }
    final id = await db.into(db.todos).insert(importData);
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    tx.applied(RecordType.todo, id);
    return id;
  }

  /// The 5-second undo window the product offers after a completion (§8.4).
  ///
  /// The timestamp stays as the *staleness* guard: any later edit clears it,
  /// and the explicit Undo action is only offered while it is present. What
  /// decides whether a plan comes back is the caller's intent
  /// ([restoreReleasedAllocations]), never "was this soon enough?" — a plain
  /// "取消完成" means the user wants the completion reversed, not that they
  /// want an old schedule resurrected.
  static const Duration completionUndoWindow = Duration(seconds: 5);

  static Future<void> setCompletion(
    AppDatabase db,
    RecordScope tx,
    int id, {
    required bool isCompleted,
    String? occurrenceId,
    bool restoreReleasedAllocations = false,
    bool autoCompleteParent = false,
  }) async {
    final existing = await _row(db, id);
    if (existing == null) throw StateError('Todo $id does not exist.');
    if (existing.rrule != null) {
      if (!isCompleted &&
          existing.status == 'COMPLETED' &&
          occurrenceId == null) {
        await db.todosDao.markIncomplete(id);
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
        tx.applied(RecordType.todo, id, previousReference: existing.dueDate);
        return;
      }
      if (occurrenceId == null) {
        throw StateError('Recurring Todo completion requires occurrenceId.');
      }
      await TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: id,
        occurrenceId: occurrenceId,
        completed: isCompleted,
        restoreReleasedAllocations: restoreReleasedAllocations,
      );
      return;
    }
    final releasing = isCompleted && existing.status != 'COMPLETED';
    final clearsOrphanLease = isCompleted && _hasLease(existing);
    if (isCompleted) {
      await db.todosDao.markComplete(id);
    } else {
      await db.todosDao.markIncomplete(id);
    }
    if (clearsOrphanLease) {
      await _clearOrphanLeaseAndSettleRuns(
        db,
        tx,
        existing,
        now: DateTime.now().toUtc(),
        outcomeNotes: 'force released on task completion',
      );
    }
    if (releasing) {
      final released = await _invalidateAllocationsAfterCompletion(db, tx, id);
      if (released.isNotEmpty) {
        await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
          TodosCompanion(
            completionReversibleUntil: Value(
              DateTime.now().add(completionUndoWindow),
            ),
          ),
        );
      }
    } else if (!isCompleted) {
      final wasReversible = existing.completionReversibleUntil;
      // Only an explicit Undo restores the plan the completion released.
      // A plain "取消完成" reopens the todo; it does not decide that the
      // schedule the user had before completing should also come back.
      if (restoreReleasedAllocations && wasReversible != null) {
        // markIncomplete above already cleared completedAt, so the identity
        // has to come from the row as it was before the reopen.
        await _restoreReleasedAllocations(
          db,
          tx,
          id,
          completedAt: existing.completedAt,
        );
      }
      if (wasReversible != null) {
        await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
          const TodosCompanion(completionReversibleUntil: Value(null)),
        );
      }
    }
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, id);
    tx.applied(RecordType.todo, id, previousReference: existing.dueDate);
    if (isCompleted && autoCompleteParent) {
      final completedAt = isCompleted && !releasing
          ? (await _row(db, id))?.completedAt ?? DateTime.now()
          : DateTime.now();
      await _completeParentIfAllSubtasksDone(
        db,
        tx,
        existing,
        childCompletedAt: completedAt,
      );
    }
  }

  /// Completes the parent through the same writer path (outbox, allocation
  /// release, history) when the child just completed was the last open
  /// subtask. Returns the parent id when it was completed here.
  static Future<int?> _completeParentIfAllSubtasksDone(
    AppDatabase db,
    RecordScope tx,
    Todo child, {
    required DateTime childCompletedAt,
  }) async {
    final parentId = child.parentId;
    if (parentId == null) return null;
    final parent = await _row(db, parentId);
    if (parent == null ||
        parent.deletedAt != null ||
        parent.status == 'COMPLETED' ||
        parent.status == 'CANCELLED' ||
        parent.rrule != null) {
      return null;
    }
    final open =
        await (db.select(db.todos)..where(
              (t) =>
                  t.parentId.equals(parentId) &
                  t.deletedAt.isNull() &
                  t.status.equals('NEEDS-ACTION'),
            ))
            .get();
    // The child just completed is already marked in the database, so any open
    // sibling left means the parent is not finished yet.
    if (open.isNotEmpty) return null;
    await setCompletion(db, tx, parentId, isCompleted: true);
    // Stamp the parent strictly after the child (one second, because the
    // column stores whole seconds) so a later reopen can tell auto-completion
    // from a parent the user completed on their own.
    final stamp = childCompletedAt.add(const Duration(seconds: 1));
    await (db.update(db.todos)..where((t) => t.id.equals(parentId))).write(
      TodosCompanion(completedAt: Value(stamp)),
    );
    return parentId;
  }

  /// Reopens a parent that was completed together with its last subtask, so
  /// an open subtask never sits under a completed parent. A parent the user
  /// completed earlier on its own keeps its state.
  static Future<void> reopenAutoCompletedParent(
    AppDatabase db,
    RecordScope tx,
    int parentId, {
    required int reopenedChildId,
    DateTime? childCompletedAt,
  }) async {
    final parent = await _row(db, parentId);
    if (parent == null || parent.status != 'COMPLETED') return;
    final parentCompletedAt = parent.completedAt;
    if (parentCompletedAt == null || childCompletedAt == null) return;
    // Auto-completion stamps the parent one second after the child; a parent
    // the user completed before the children is never reopened.
    if (!parentCompletedAt.isAfter(childCompletedAt)) return;
    if (parentCompletedAt.difference(childCompletedAt) >
        const Duration(seconds: 2)) {
      return;
    }
    final siblings =
        await (db.select(db.todos)..where(
              (t) =>
                  t.parentId.equals(parentId) &
                  t.id.equals(reopenedChildId).not() &
                  t.deletedAt.isNull() &
                  t.status.equals('NEEDS-ACTION'),
            ))
            .get();
    if (siblings.isNotEmpty) return;
    await setCompletion(db, tx, parentId, isCompleted: false);
  }

  /// Reopens exactly the allocations the completion above released.
  ///
  /// Only rows still `invalidatedByCompletion` are touched: if the user
  /// cancelled or re-planned one in between, that decision is newer than the
  /// undo and must win.
  static Future<void> _restoreReleasedAllocations(
    AppDatabase db,
    RecordScope tx,
    int id, {
    required DateTime? completedAt,
  }) async {
    if (completedAt == null) return;
    final completedUtc = completedAt.toUtc();
    final rows =
        await (db.select(db.taskAllocations)..where(
              (a) =>
                  a.todoId.equals(id) &
                  a.state.equals('invalidatedByCompletion'),
            ))
            .get();
    final now = DateTime.now();
    for (final allocation in rows) {
      // Each invalidation carries the completion instant that released it.
      // Undoing this completion must not resurrect a block an earlier
      // completion had already released.
      if (allocation.updatedAt.toUtc().millisecondsSinceEpoch !=
          completedUtc.millisecondsSinceEpoch) {
        continue;
      }
      await (db.update(
        db.taskAllocations,
      )..where((a) => a.id.equals(allocation.id))).write(
        TaskAllocationsCompanion(
          state: const Value('active'),
          updatedAt: Value(now),
        ),
      );
      await SyncOutbox.enqueueUpsert(
        db,
        RecordType.taskAllocation,
        allocation.id,
      );
      tx.taskAllocationChanged(allocation.id);
    }
  }

  static Future<void> softDelete(AppDatabase db, RecordScope tx, int id) async {
    final descendants = await _allDescendantIds(db, id);
    final ids = <int>[id, ...descendants];
    final previous = await _dueDates(db, ids);
    final targets = await SyncOutbox.captureDeletes(db, RecordType.todo, ids);
    final now = DateTime.now();
    // Soft delete parent and all descendants with the same timestamp so no
    // orphan rows keep showing up in lists or as ghost reminders.
    await (db.update(db.todos)..where((t) => t.id.isIn(ids))).write(
      TodosCompanion(
        deletedAt: Value(now),
        updatedAt: Value(now),
        lastModifiedBy: const Value('human'),
      ),
    );
    await SyncOutbox.enqueueDeletes(db, targets);
    for (final tid in ids) {
      tx.applied(RecordType.todo, tid, previousReference: previous[tid]);
    }
  }

  static Future<List<int>> restore(
    AppDatabase db,
    RecordScope tx,
    int id,
  ) async {
    final row = await _row(db, id);
    // Restoring a child under still-trashed ancestors would hide it in the
    // active lists — walk up and untrash the whole deleted ancestor chain,
    // guarding against corrupted parent cycles.
    final trashedAncestorIds = <int>[];
    final visitedAncestors = <int>{id};
    var parentRefId = row?.parentId;
    while (parentRefId != null && visitedAncestors.add(parentRefId)) {
      final parent = await _row(db, parentRefId);
      if (parent == null) break;
      if (parent.deletedAt != null) {
        trashedAncestorIds.add(parent.id);
      }
      parentRefId = parent.parentId;
    }
    final descendants = await _allDescendantIds(db, id);
    final seen = <int>{id, ...trashedAncestorIds};
    final restored = <int>[
      id,
      ...trashedAncestorIds,
      for (final descendant in descendants)
        if (seen.add(descendant)) descendant,
    ];
    final previous = await _dueDates(db, restored);
    final now = DateTime.now();
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(now),
        lastModifiedBy: const Value('human'),
      ),
    );
    if (trashedAncestorIds.isNotEmpty) {
      await (db.update(
        db.todos,
      )..where((t) => t.id.isIn(trashedAncestorIds))).write(
        TodosCompanion(deletedAt: const Value(null), updatedAt: Value(now)),
      );
    }
    // Mirror cascade-delete: restoring a parent must also pull all its
    // descendants out of the trash, or they stay orphaned there.
    if (descendants.isNotEmpty) {
      await (db.update(
        db.todos,
      )..where((t) => t.id.isIn(descendants) & t.deletedAt.isNotNull())).write(
        TodosCompanion(deletedAt: const Value(null), updatedAt: Value(now)),
      );
    }
    for (final tid in restored) {
      await SyncOutbox.enqueueUpsert(db, RecordType.todo, tid);
    }
    for (final tid in restored) {
      tx.applied(RecordType.todo, tid, previousReference: previous[tid]);
    }
    return restored;
  }

  static Future<void> permanentDelete(
    AppDatabase db,
    RecordScope tx,
    int id,
  ) async {
    final descendants = await _allDescendantIds(db, id);
    final ids = <int>[id, ...descendants];
    final todos = await (db.select(
      db.todos,
    )..where((t) => t.id.isIn(ids))).get();
    final todoSyncIds = todos
        .map((todo) => todo.syncId)
        .whereType<String>()
        .toList();
    final reminderIds = await ReminderWriter.idsByParent(db, 'todo', ids);
    final allocations = await _allocationsForTodos(db, ids, todoSyncIds);
    final allocationTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.taskAllocation,
      allocations.map((row) => row.id).toList(),
    );
    final instanceStates = await _taskInstanceStatesForTodos(
      db,
      ids,
      todoSyncIds,
    );
    final instanceStateTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.taskInstanceState,
      instanceStates.map((row) => row.id).toList(),
    );
    final agentRuns = await AgentRunWriter.forTodos(db, ids, todoSyncIds);
    final agentRunTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.agentRun,
      agentRuns.map((row) => row.id).toList(),
    );
    final targets = await SyncOutbox.captureDeletes(
      db,
      RecordType.todo,
      ids,
      hardDelete: true,
    );
    await _enqueueChildDeletes(db, ids);
    await SyncOutbox.enqueueDeletes(db, allocationTargets);
    await SyncOutbox.enqueueDeletes(db, instanceStateTargets);
    await SyncOutbox.enqueueDeletes(db, agentRunTargets);
    await SyncOutbox.enqueueDeletes(db, targets);
    // FK-safe delete order (mirrors emptyTrash): child-rows first, todo rows
    // last, all in one transaction.
    for (final tid in ids) {
      await (db.delete(db.todoTags)..where((t) => t.todoId.equals(tid))).go();
    }
    await (db.delete(
      db.attachments,
    )..where((t) => t.parentType.equals('todo') & t.parentId.isIn(ids))).go();
    await (db.delete(
      db.reminders,
    )..where((t) => t.parentType.equals('todo') & t.parentId.isIn(ids))).go();
    await _deleteTaskAllocations(db, tx, ids, todoSyncIds);
    await _deleteTaskInstanceStates(db, tx, instanceStates);
    await AgentRunWriter.deleteRows(db, agentRuns);
    await (db.delete(db.todos)..where((t) => t.id.isIn(ids))).go();
    for (final tid in ids) {
      tx.removed(
        RecordType.todo,
        tid,
        reminderIds: reminderIds[tid] ?? const <int>[],
      );
    }
  }

  /// Permanent deletion must propagate child delete facts through the
  /// outbox: local FK cascades are invisible to other devices. Rows without a
  /// syncId were never uploaded and have nothing to tombstone on the server.
  static Future<void> _enqueueChildDeletes(
    AppDatabase db,
    List<int> todoIds,
  ) async {
    if (todoIds.isEmpty) return;
    final reminders =
        await (db.select(db.reminders)..where(
              (t) => t.parentType.equals('todo') & t.parentId.isIn(todoIds),
            ))
            .get();
    await SyncOutbox.enqueueDeletes(
      db,
      await SyncOutbox.captureDeletes(
        db,
        RecordType.reminder,
        reminders.map((row) => row.id).toList(),
      ),
    );
    final attachments =
        await (db.select(db.attachments)..where(
              (t) => t.parentType.equals('todo') & t.parentId.isIn(todoIds),
            ))
            .get();
    await SyncOutbox.enqueueDeletes(
      db,
      await SyncOutbox.captureDeletes(
        db,
        RecordType.attachment,
        attachments.map((row) => row.id).toList(),
      ),
    );
    final links = await (db.select(
      db.todoTags,
    )..where((t) => t.todoId.isIn(todoIds))).get();
    for (final link in links) {
      await SyncOutbox.enqueueTagAssociationDelete(
        db,
        parentType: 'todo',
        parentId: link.todoId,
        tagId: link.tagId,
      );
    }
  }

  /// Hard-deletes trashed to-dos. With [before], only rows whose `deletedAt`
  /// is strictly earlier than [before] are removed; a row deleted at exactly
  /// [before] stays (retention cutoff is exclusive).
  static Future<int> emptyTrash(
    AppDatabase db,
    RecordScope tx, {
    DateTime? before,
  }) async {
    final query = db.select(db.todos)
      ..where((t) => t.deletedAt.isNotNull());
    if (before != null) {
      query.where((t) => t.deletedAt.isSmallerThanValue(before));
    }
    final deleted = await query.get();
    final ids = deleted.map((t) => t.id).toList();
    if (ids.isEmpty) return 0;
    final todoSyncIds = deleted
        .map((todo) => todo.syncId)
        .whereType<String>()
        .toList();
    final reminderIds = await ReminderWriter.idsByParent(db, 'todo', ids);
    final allocations = await _allocationsForTodos(db, ids, todoSyncIds);
    final allocationTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.taskAllocation,
      allocations.map((row) => row.id).toList(),
    );
    final instanceStates = await _taskInstanceStatesForTodos(
      db,
      ids,
      todoSyncIds,
    );
    final instanceStateTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.taskInstanceState,
      instanceStates.map((row) => row.id).toList(),
    );
    final agentRuns = await AgentRunWriter.forTodos(db, ids, todoSyncIds);
    final agentRunTargets = await SyncOutbox.captureDeletes(
      db,
      RecordType.agentRun,
      agentRuns.map((row) => row.id).toList(),
    );
    final targets = await SyncOutbox.captureDeletes(
      db,
      RecordType.todo,
      ids,
      hardDelete: true,
    );
    await _enqueueChildDeletes(db, ids);
    await SyncOutbox.enqueueDeletes(db, allocationTargets);
    await SyncOutbox.enqueueDeletes(db, instanceStateTargets);
    await SyncOutbox.enqueueDeletes(db, agentRunTargets);
    await SyncOutbox.enqueueDeletes(db, targets);
    await _deleteTaskAllocations(db, tx, ids, todoSyncIds);
    await _deleteTaskInstanceStates(db, tx, instanceStates);
    await AgentRunWriter.deleteRows(db, agentRuns);
    await db.todosDao.emptyTrash(before: before);
    for (final id in ids) {
      tx.removed(
        RecordType.todo,
        id,
        reminderIds: reminderIds[id] ?? const <int>[],
      );
    }
    return ids.length;
  }

  static bool _hasLease(Todo todo) =>
      todo.claimedByAgent != null ||
      todo.claimedByModel != null ||
      todo.claimToken != null ||
      todo.claimedAt != null ||
      todo.claimExpiresAt != null;

  static Future<void> _clearOrphanLeaseAndSettleRuns(
    AppDatabase db,
    RecordScope tx,
    Todo existing, {
    required DateTime now,
    required String outcomeNotes,
  }) async {
    await (db.update(db.todos)..where((t) => t.id.equals(existing.id))).write(
      TodosCompanion(
        claimedByAgent: const Value(null),
        claimedByModel: const Value(null),
        claimToken: const Value(null),
        claimedAt: const Value(null),
        claimExpiresAt: const Value(null),
        updatedAt: Value(now),
        lastModifiedBy: const Value('human'),
      ),
    );
    await AgentRunWriter.forceReleaseRunningForTodo(
      db,
      tx,
      todoId: existing.id,
      todoSyncId: existing.syncId,
      claimToken: existing.claimToken,
      now: now,
      outcomeNotes: outcomeNotes,
    );
  }

  /// Clears all 5 agent-lease columns on [todoId] and marks any matching
  /// `running` `agent_runs` row as `force_released` inside a single
  /// [RecordScope.run] transaction, enqueueing both records into the outbox.
  static Future<bool> forceReleaseClaim(
    AppDatabase db,
    int todoId, {
    DateTime? now,
    String outcomeNotes = 'force released by user',
  }) => RecordScope.run(db, (tx) async {
    final existing = await _row(db, todoId);
    if (existing == null) throw StateError('Todo $todoId does not exist.');
    if (!_hasLease(existing)) return false;
    final effectiveNow = (now ?? DateTime.now()).toUtc();
    await _clearOrphanLeaseAndSettleRuns(
      db,
      tx,
      existing,
      now: effectiveNow,
      outcomeNotes: outcomeNotes,
    );
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, todoId);
    tx.applied(RecordType.todo, todoId, previousReference: existing.dueDate);
    return true;
  });

  static Future<void> clearSyncState(AppDatabase db, RecordScope tx) async {
    await db
        .update(db.todos)
        .write(
          TodosCompanion(serverRev: const Value(0), syncId: const Value(null)),
        );
    tx.bulkChanged(RecordType.todo, reason: 'identity-reset');
  }

  // 远端真值落地（同步 applier）：只写行 + 登记，不回灌 outbox（见 event_writer
  // 同名声明的 WHY）。
  static Future<void> applyRemote(
    AppDatabase db,
    RecordScope tx, {
    required int? existingId,
    required TodosCompanion data,
    required TodoRecurrence recurrence,
    required DateTime? previousReference,
  }) async {
    final recurrenceData = recurrence.recurrenceColumns();
    final legacyEvidence =
        recurrence.isUnknownLegacy && !data.recurrenceEvidence.present
        ? Value(
            const LegacyRecurrenceEvidence(
              source: 'sync',
              timeSemantic: 'unknown',
            ).encode(),
          )
        : data.recurrenceEvidence;
    final effective = data.copyWith(
      recurrenceAnchorSource: recurrenceData.recurrenceAnchorSource,
      recurrenceValueType: recurrenceData.recurrenceValueType,
      recurrenceAnchorValue: recurrenceData.recurrenceAnchorValue,
      recurrenceTimeZone: recurrenceData.recurrenceTimeZone,
      recurrenceRule: recurrenceData.recurrenceRule,
      recurrenceLegacyState: recurrenceData.recurrenceLegacyState,
      recurrenceRevision: recurrenceData.recurrenceRevision,
      recurrenceEvidence: legacyEvidence,
    );
    if (existingId == null) {
      final id = await db.into(db.todos).insert(effective);
      await _resolveTaskAllocations(db, tx, id);
      tx.applied(RecordType.todo, id);
      return;
    }
    await (db.update(
      db.todos,
    )..where((t) => t.id.equals(existingId))).write(effective);
    await ReminderWriter.shiftForReferenceChange(
      db,
      parentType: 'todo',
      parentId: existingId,
      previous: previousReference,
      next: data.dueDate.present ? data.dueDate.value : previousReference,
      onlyUnsynced: true,
      enqueue: false,
    );
    await _invalidateAllocationsAfterCompletion(
      db,
      tx,
      existingId,
      queueSync: false,
    );
    await _resolveTaskAllocations(db, tx, existingId);
    tx.applied(
      RecordType.todo,
      existingId,
      previousReference: previousReference,
    );
  }

  // 远端 tombstone：父行进回收站、reminder 行保留为惰性（同 event_writer 的
  // applyRemoteTombstone）。
  static Future<void> applyRemoteTombstone(
    AppDatabase db,
    RecordScope tx,
    int id, {
    required DateTime serverTs,
    required int rev,
  }) async {
    final reminderIds = await ReminderWriter.idsOfParent(db, 'todo', id);
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        deletedAt: Value(serverTs),
        updatedAt: Value(serverTs),
        serverRev: Value(rev),
      ),
    );
    tx.removed(RecordType.todo, id, reminderIds: reminderIds);
  }

  static Future<bool> applyRemoteHardDelete(
    AppDatabase db,
    RecordScope tx, {
    required String syncId,
    required int? localId,
  }) async {
    final states =
        await (db.select(db.taskInstanceStates)..where(
              (row) =>
                  row.todoSyncId.equals(syncId) |
                  (localId == null
                      ? const Constant(false)
                      : row.todoId.equals(localId)),
            ))
            .get();
    final allocations =
        await (db.select(db.taskAllocations)..where(
              (row) =>
                  row.todoSyncId.equals(syncId) |
                  (localId == null
                      ? const Constant(false)
                      : row.todoId.equals(localId)),
            ))
            .get();
    if (allocations.isNotEmpty) {
      final ids = allocations.map((row) => row.id).toList();
      await (db.delete(
        db.taskAllocations,
      )..where((row) => row.id.isIn(ids))).go();
      for (final allocation in allocations) {
        tx.taskAllocationChanged(allocation.id);
      }
    }
    await _deleteTaskInstanceStates(db, tx, states);
    final agentRuns = await AgentRunWriter.forTodos(
      db,
      localId == null ? const <int>[] : [localId],
      [syncId],
    );
    await AgentRunWriter.deleteRows(db, agentRuns);
    if (localId == null) {
      return allocations.isNotEmpty || states.isNotEmpty || agentRuns.isNotEmpty;
    }
    final reminderIds = await ReminderWriter.idsOfParent(db, 'todo', localId);
    await (db.delete(
      db.todoTags,
    )..where((row) => row.todoId.equals(localId))).go();
    await (db.delete(db.attachments)..where(
          (row) => row.parentType.equals('todo') & row.parentId.equals(localId),
        ))
        .go();
    await (db.delete(db.reminders)..where(
          (row) => row.parentType.equals('todo') & row.parentId.equals(localId),
        ))
        .go();
    await (db.delete(db.todos)..where((row) => row.id.equals(localId))).go();
    tx.removed(RecordType.todo, localId, reminderIds: reminderIds);
    return true;
  }

  static Future<List<TaskInstanceState>> _taskInstanceStatesForTodos(
    AppDatabase db,
    List<int> todoIds,
    List<String> todoSyncIds,
  ) {
    if (todoIds.isEmpty) return Future.value(const []);
    return (db.select(db.taskInstanceStates)..where(
          (row) =>
              row.todoId.isIn(todoIds) |
              (todoSyncIds.isEmpty
                  ? const Constant(false)
                  : row.todoSyncId.isIn(todoSyncIds)),
        ))
        .get();
  }

  static Future<void> _deleteTaskInstanceStates(
    AppDatabase db,
    RecordScope tx,
    List<TaskInstanceState> states,
  ) async {
    if (states.isEmpty) return;
    final ids = states.map((row) => row.id).toList();
    await (db.delete(
      db.taskInstanceStates,
    )..where((row) => row.id.isIn(ids))).go();
    for (final state in states) {
      tx.taskInstanceStateChanged(state.id);
    }
  }

  // 只推进 rev，不重复登记 removed（同 event_writer 的 applyRemoteRev）；
  // 同一次远端墓碑写入服务端墓碑时间 [tombstoneAt]，让本机软删行的
  // deletedAt/updatedAt 与服务端真值收敛。
  static Future<void> applyRemoteRev(
    AppDatabase db,
    RecordScope tx,
    int id,
    int rev, {
    DateTime? tombstoneAt,
  }) async {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        serverRev: Value(rev),
        deletedAt: tombstoneAt == null ? const Value.absent() : Value(tombstoneAt),
        updatedAt: tombstoneAt == null ? const Value.absent() : Value(tombstoneAt),
      ),
    );
  }

  static Future<Todo?> _row(AppDatabase db, int id) {
    return (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  static Future<Todo?> _activeRow(AppDatabase db, int id) {
    return (db.select(
      db.todos,
    )..where((t) => t.id.equals(id) & t.deletedAt.isNull())).getSingleOrNull();
  }

  static Future<List<Todo>> _activeChildren(AppDatabase db, int parentId) {
    return (db.select(
      db.todos,
    )..where((t) => t.parentId.equals(parentId) & t.deletedAt.isNull())).get();
  }

  static String _normalizedSpace(String? raw) {
    final trimmed = raw?.trim();
    return (trimmed == null || trimmed.isEmpty)
        ? personalSpaceSlug
        : trimmed;
  }

  static Future<Map<int, DateTime?>> _dueDates(
    AppDatabase db,
    List<int> ids,
  ) async {
    if (ids.isEmpty) return <int, DateTime?>{};
    final rows = await (db.select(
      db.todos,
    )..where((t) => t.id.isIn(ids))).get();
    return <int, DateTime?>{for (final row in rows) row.id: row.dueDate};
  }

  static Future<void> _deleteTaskAllocations(
    AppDatabase db,
    RecordScope tx,
    List<int> todoIds,
    List<String> todoSyncIds,
  ) async {
    final allocations = await _allocationsForTodos(db, todoIds, todoSyncIds);
    if (allocations.isEmpty) return;
    final allocationIds = allocations.map((row) => row.id).toList();
    await (db.delete(
      db.taskAllocations,
    )..where((row) => row.id.isIn(allocationIds))).go();
    for (final allocation in allocations) {
      tx.taskAllocationChanged(allocation.id);
    }
  }

  static Future<List<TaskAllocation>> _allocationsForTodos(
    AppDatabase db,
    List<int> todoIds,
    List<String> todoSyncIds,
  ) {
    if (todoIds.isEmpty && todoSyncIds.isEmpty) {
      return Future.value(const <TaskAllocation>[]);
    }
    return (db.select(db.taskAllocations)..where(
          (row) =>
              (todoIds.isEmpty
                  ? const Constant(false)
                  : row.todoId.isIn(todoIds)) |
              (todoSyncIds.isEmpty
                  ? const Constant(false)
                  : row.todoSyncId.isIn(todoSyncIds)),
        ))
        .get();
  }

  static Future<void> _resolveTaskAllocations(
    AppDatabase db,
    RecordScope tx,
    int todoId,
  ) async {
    final todo = await _row(db, todoId);
    final syncId = todo?.syncId;
    if (todo == null || syncId == null) return;
    final allocations =
        await (db.select(db.taskAllocations)..where(
              (row) => row.todoSyncId.equals(syncId) & row.todoId.isNull(),
            ))
            .get();
    for (final allocation in allocations) {
      final invalidated =
          todo.status == 'COMPLETED' &&
          todo.completedAt != null &&
          allocation.state == 'active' &&
          allocation.startAt.toUtc().millisecondsSinceEpoch >=
              todo.completedAt!.toUtc().millisecondsSinceEpoch;
      await (db.update(
        db.taskAllocations,
      )..where((row) => row.id.equals(allocation.id))).write(
        TaskAllocationsCompanion(
          todoId: Value(todoId),
          state: invalidated
              ? const Value('invalidatedByCompletion')
              : const Value.absent(),
        ),
      );
      tx.taskAllocationChanged(allocation.id);
    }
  }

  /// Marks every allocation that this completion released, and returns them.
  ///
  /// Returning the ids is what lets the undo window restore precisely these
  /// rows instead of guessing which of the todo's allocations were "future"
  /// at the time.
  static Future<List<int>> _invalidateAllocationsAfterCompletion(
    AppDatabase db,
    RecordScope tx,
    int todoId, {
    bool queueSync = true,
  }) async {
    final todo = await _row(db, todoId);
    final completedAt = todo?.completedAt;
    if (todo == null ||
        todo.rrule != null ||
        todo.status != 'COMPLETED' ||
        completedAt == null) {
      return const <int>[];
    }
    final completionMs = completedAt.toUtc().millisecondsSinceEpoch;
    final allocations = await (db.select(
      db.taskAllocations,
    )..where((a) => a.todoId.equals(todoId) & a.state.equals('active'))).get();
    final released = <int>[];
    for (final allocation in allocations) {
      if (allocation.startAt.toUtc().millisecondsSinceEpoch < completionMs) {
        continue;
      }
      await (db.update(
        db.taskAllocations,
      )..where((a) => a.id.equals(allocation.id))).write(
        TaskAllocationsCompanion(
          state: const Value('invalidatedByCompletion'),
          // The completion instant is the identity the undo matches on.
          updatedAt: Value(completedAt),
        ),
      );
      if (queueSync) {
        await SyncOutbox.enqueueUpsert(
          db,
          RecordType.taskAllocation,
          allocation.id,
        );
      }
      tx.taskAllocationChanged(allocation.id);
      released.add(allocation.id);
    }
    return released;
  }

  static Future<bool> _hasAncestor(
    AppDatabase db,
    int startId,
    int targetId,
  ) async {
    final visited = <int>{};
    int? current = startId;
    while (current != null && visited.add(current)) {
      if (current == targetId) return true;
      final row = await _row(db, current);
      current = row?.parentId;
    }
    return false;
  }

  static Future<List<int>> _allDescendantIds(AppDatabase db, int rootId) async {
    final result = <int>[];
    final visited = <int>{rootId};
    var currentParents = [rootId];
    while (currentParents.isNotEmpty) {
      final children = await (db.select(
        db.todos,
      )..where((t) => t.parentId.isIn(currentParents))).get();
      if (children.isEmpty) break;
      final childIds = <int>[];
      for (final child in children) {
        if (visited.add(child.id)) {
          result.add(child.id);
          childIds.add(child.id);
        }
      }
      currentParents = childIds;
    }
    return result;
  }
}
