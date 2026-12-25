import 'package:drift/drift.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'sync_outbox.dart';

/// A local event/todo row that carried a different syncId before a server
/// record matched it through `icsUid` (S-10).
///
/// [localId] is the surviving row, now rekeyed to the canonical syncId by
/// [prepareDuplicateFoldByLocalId]; [oldSyncId] is the identity it used to
/// carry (its outbox ops and snapshot are obsolete); [oldReference] is its
/// reference instant before the canonical record was applied, so relative
/// reminder offsets stay meaningful when children are repointed.
class DuplicateFold {
  const DuplicateFold({
    required this.localId,
    required this.oldSyncId,
    required this.oldReference,
  });

  final int localId;
  final String? oldSyncId;
  final DateTime? oldReference;
}

/// Phase 1 of folding the local row [duplicateLocalId] into [canonicalSyncId]:
/// rekey that row to the canonical syncId so the applier that runs next finds
/// it by identity instead of inserting a second copy.
///
/// Returns null when the row is gone or already carries the canonical id.
Future<DuplicateFold?> prepareDuplicateFoldByLocalId(
  AppDatabase db, {
  required RecordType type,
  required int duplicateLocalId,
  required String canonicalSyncId,
}) async {
  final isEvent = type == RecordType.event;
  final int id;
  final String? syncId;
  final DateTime? reference;
  if (isEvent) {
    final row = await (db.select(
      db.events,
    )..where((t) => t.id.equals(duplicateLocalId))).getSingleOrNull();
    if (row == null) return null;
    id = row.id;
    syncId = row.syncId;
    reference = row.startDt;
  } else {
    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(duplicateLocalId))).getSingleOrNull();
    if (row == null) return null;
    id = row.id;
    syncId = row.syncId;
    reference = row.dueDate;
  }
  if (syncId == canonicalSyncId) return null;
  if (isEvent) {
    await (db.update(db.events)..where((t) => t.id.equals(id))).write(
      EventsCompanion(
        syncId: Value(canonicalSyncId),
        serverRev: const Value(0),
      ),
    );
  } else {
    await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        syncId: Value(canonicalSyncId),
        serverRev: const Value(0),
      ),
    );
  }
  return DuplicateFold(
    localId: id,
    oldSyncId: syncId,
    oldReference: reference,
  );
}

/// Phase 2 of folding: after the canonical record has been applied to
/// [fold.localId], move every child of that row onto the canonical identity,
/// queue the children whose payloads changed, and drop the outbox ops keyed
/// by the old identity.
///
/// Returns the obsolete sync ids mapped to their record type. The caller
/// removes their snapshots; ids that had a snapshot were already acknowledged
/// by the server under the old identity and need a delete op to avoid an
/// orphaned server row (see `SyncEngine._applyRemote`).
Future<Map<String, RecordType>> completeDuplicateFold(
  AppDatabase db,
  RecordScope tx, {
  required RecordType type,
  required DuplicateFold fold,
  required String canonicalSyncId,
}) async {
  final obsolete = <String, RecordType>{};
  final oldSyncId = fold.oldSyncId;
  if (oldSyncId != null &&
      oldSyncId.isNotEmpty &&
      oldSyncId != canonicalSyncId) {
    obsolete[oldSyncId] = type;
  }
  final id = fold.localId;
  final parentType = type == RecordType.event ? 'event' : 'todo';
  final newReference = type == RecordType.event
      ? (await (db.select(
          db.events,
        )..where((t) => t.syncId.equals(canonicalSyncId))).getSingleOrNull())
          ?.startDt
      : (await (db.select(
          db.todos,
        )..where((t) => t.syncId.equals(canonicalSyncId))).getSingleOrNull())
          ?.dueDate;
  await _repointReminders(
    db,
    parentType: parentType,
    parentId: id,
    fromSyncId: oldSyncId,
    toSyncId: canonicalSyncId,
    oldReference: fold.oldReference,
    newReference: newReference,
  );
  await _repointAttachments(
    db,
    parentType: parentType,
    parentId: id,
    fromSyncId: oldSyncId,
    toSyncId: canonicalSyncId,
  );
  await _repointTagLinks(
    db,
    parentType: parentType,
    parentId: id,
    fromSyncId: oldSyncId,
    toSyncId: canonicalSyncId,
    obsolete: obsolete,
  );
  if (type == RecordType.todo) {
    await _repointAllocations(
      db,
      tx,
      todoId: id,
      fromSyncId: oldSyncId,
      toSyncId: canonicalSyncId,
    );
    await _repointInstanceStates(
      db,
      tx,
      todoId: id,
      fromSyncId: oldSyncId,
      toSyncId: canonicalSyncId,
      obsolete: obsolete,
    );
    await _repointSubtasks(db, todoId: id);
  }
  await _dropObsoleteOps(db, obsolete);
  return obsolete;
}

Future<void> _repointReminders(
  AppDatabase db, {
  required String parentType,
  required int parentId,
  required String? fromSyncId,
  required String toSyncId,
  required DateTime? oldReference,
  required DateTime? newReference,
}) async {
  final hasSync = fromSyncId != null && fromSyncId.isNotEmpty;
  final rows =
      await (db.select(db.reminders)..where(
            (t) =>
                t.parentType.equals(parentType) &
                (t.parentId.equals(parentId) |
                    (hasSync
                        ? t.parentSyncId.equals(fromSyncId)
                        : const Constant(false))),
          ))
          .get();
  for (final row in rows) {
    final offset =
        row.offsetSeconds ??
        oldReference?.difference(row.triggerTime).inSeconds;
    final trigger = offset != null && newReference != null
        ? newReference.subtract(Duration(seconds: offset))
        : row.triggerTime;
    if (row.parentId == parentId &&
        row.parentSyncId == toSyncId &&
        row.offsetSeconds == offset &&
        row.triggerTime.isAtSameMomentAs(trigger)) {
      continue;
    }
    await (db.update(db.reminders)..where((t) => t.id.equals(row.id))).write(
      RemindersCompanion(
        parentId: Value(parentId),
        parentSyncId: Value(toSyncId),
        offsetSeconds: Value(offset),
        triggerTime: Value(trigger),
      ),
    );
    await SyncOutbox.enqueueUpsert(db, RecordType.reminder, row.id);
  }
}

Future<void> _repointAttachments(
  AppDatabase db, {
  required String parentType,
  required int parentId,
  required String? fromSyncId,
  required String toSyncId,
}) async {
  final hasSync = fromSyncId != null && fromSyncId.isNotEmpty;
  final rows =
      await (db.select(db.attachments)..where(
            (t) =>
                t.parentType.equals(parentType) &
                (t.parentId.equals(parentId) |
                    (hasSync
                        ? t.parentSyncId.equals(fromSyncId)
                        : const Constant(false))),
          ))
          .get();
  for (final row in rows) {
    if (row.parentId == parentId && row.parentSyncId == toSyncId) continue;
    await (db.update(db.attachments)..where((t) => t.id.equals(row.id))).write(
      AttachmentsCompanion(
        parentId: Value(parentId),
        parentSyncId: Value(toSyncId),
      ),
    );
    await SyncOutbox.enqueueUpsert(db, RecordType.attachment, row.id);
  }
}

Future<void> _repointTagLinks(
  AppDatabase db, {
  required String parentType,
  required int parentId,
  required String? fromSyncId,
  required String toSyncId,
  required Map<String, RecordType> obsolete,
}) async {
  if (parentType == 'event') {
    final links = await (db.select(
      db.eventTags,
    )..where((t) => t.eventId.equals(parentId))).get();
    for (final link in links) {
      final tagId = link.tagId;
      final tag = await (db.select(
        db.tags,
      )..where((t) => t.id.equals(tagId))).getSingleOrNull();
      if (tag == null) continue;
      final tagSyncId = tag.syncId;
      if (tagSyncId != null && tagSyncId.isNotEmpty) {
        if (fromSyncId != null && fromSyncId.isNotEmpty) {
          obsolete['tagassoc_event_${fromSyncId}_$tagSyncId'] =
              RecordType.tagAssociation;
        }
        final canonicalId = 'tagassoc_event_${toSyncId}_$tagSyncId';
        if (link.syncId == canonicalId) continue;
      }
      await (db.update(db.eventTags)
            ..where((t) => t.eventId.equals(parentId) & t.tagId.equals(tagId)))
          .write(
            const EventTagsCompanion(
              syncId: Value(null),
              serverRev: Value(0),
            ),
          );
      if (tag.syncId == null || tag.syncId!.isEmpty) {
        await SyncOutbox.enqueueUpsert(db, RecordType.tag, tag.id);
      }
      await SyncOutbox.enqueueTagAssociationUpsert(
        db,
        parentType: 'event',
        parentId: parentId,
        tagId: tagId,
      );
    }
    return;
  }
  final links = await (db.select(
    db.todoTags,
  )..where((t) => t.todoId.equals(parentId))).get();
  for (final link in links) {
    final tagId = link.tagId;
    final tag = await (db.select(
      db.tags,
    )..where((t) => t.id.equals(tagId))).getSingleOrNull();
    if (tag == null) continue;
    final tagSyncId = tag.syncId;
    if (tagSyncId != null && tagSyncId.isNotEmpty) {
      if (fromSyncId != null && fromSyncId.isNotEmpty) {
        obsolete['tagassoc_todo_${fromSyncId}_$tagSyncId'] =
            RecordType.tagAssociation;
      }
      final canonicalId = 'tagassoc_todo_${toSyncId}_$tagSyncId';
      if (link.syncId == canonicalId) continue;
    }
    await (db.update(db.todoTags)
          ..where((t) => t.todoId.equals(parentId) & t.tagId.equals(tagId)))
        .write(
          const TodoTagsCompanion(
            syncId: Value(null),
            serverRev: Value(0),
          ),
        );
    if (tag.syncId == null || tag.syncId!.isEmpty) {
      await SyncOutbox.enqueueUpsert(db, RecordType.tag, tag.id);
    }
    await SyncOutbox.enqueueTagAssociationUpsert(
      db,
      parentType: 'todo',
      parentId: parentId,
      tagId: tagId,
    );
  }
}

Future<void> _repointAllocations(
  AppDatabase db,
  RecordScope tx, {
  required int todoId,
  required String? fromSyncId,
  required String toSyncId,
}) async {
  final hasSync = fromSyncId != null && fromSyncId.isNotEmpty;
  final rows =
      await (db.select(db.taskAllocations)..where(
            (t) =>
                t.todoId.equals(todoId) |
                (hasSync
                    ? t.todoSyncId.equals(fromSyncId)
                    : const Constant(false)),
          ))
          .get();
  for (final row in rows) {
    if (row.todoId == todoId && row.todoSyncId == toSyncId) continue;
    await (db.update(
      db.taskAllocations,
    )..where((t) => t.id.equals(row.id))).write(
      TaskAllocationsCompanion(
        todoId: Value(todoId),
        todoSyncId: Value(toSyncId),
      ),
    );
    tx.taskAllocationChanged(row.id);
    await SyncOutbox.enqueueUpsert(db, RecordType.taskAllocation, row.id);
  }
}

Future<void> _repointInstanceStates(
  AppDatabase db,
  RecordScope tx, {
  required int todoId,
  required String? fromSyncId,
  required String toSyncId,
  required Map<String, RecordType> obsolete,
}) async {
  final hasSync = fromSyncId != null && fromSyncId.isNotEmpty;
  final rows =
      await (db.select(db.taskInstanceStates)..where(
            (t) =>
                t.todoId.equals(todoId) |
                (hasSync
                    ? t.todoSyncId.equals(fromSyncId)
                    : const Constant(false)),
          ))
          .get();
  for (final row in rows) {
    final newSyncId = taskInstanceStateRecordId(toSyncId, row.occurrenceId);
    if (row.syncId != newSyncId) {
      obsolete[row.syncId] = RecordType.taskInstanceState;
    } else if (row.todoId == todoId && row.todoSyncId == toSyncId) {
      continue;
    }
    await (db.update(
      db.taskInstanceStates,
    )..where((t) => t.id.equals(row.id))).write(
      TaskInstanceStatesCompanion(
        syncId: Value(newSyncId),
        todoSyncId: Value(toSyncId),
        todoId: Value(todoId),
        serverRev: const Value(0),
      ),
    );
    tx.taskInstanceStateChanged(row.id);
    await SyncOutbox.enqueueUpsert(db, RecordType.taskInstanceState, row.id);
  }
}

Future<void> _repointSubtasks(
  AppDatabase db, {
  required int todoId,
}) async {
  final children = await (db.select(
    db.todos,
  )..where((t) => t.parentId.equals(todoId))).get();
  for (final child in children) {
    if (child.deletedAt != null) continue;
    await SyncOutbox.enqueueUpsert(db, RecordType.todo, child.id);
  }
}

Future<void> _dropObsoleteOps(
  AppDatabase db,
  Map<String, RecordType> obsolete,
) async {
  final byType = <RecordType, List<String>>{};
  for (final entry in obsolete.entries) {
    if (entry.key.isEmpty) continue;
    byType.putIfAbsent(entry.value, () => []).add(entry.key);
  }
  for (final entry in byType.entries) {
    await (db.delete(db.syncOutbox)..where(
          (t) =>
              t.type.equals(entry.key.wireName) &
              t.recordId.isIn(entry.value),
        )).go();
  }
}
