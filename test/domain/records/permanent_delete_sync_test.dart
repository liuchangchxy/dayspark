import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/event_writer.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  Future<Map<String, SyncOutboxEntry>> outboxByRecord() async {
    final rows = await db.select(db.syncOutbox).get();
    return {for (final row in rows) row.recordId: row};
  }

  test('permanent todo delete enqueues child delete facts', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final tagId = await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(name: 'work', syncId: const Value('tag-sync')),
        );
    final todoId = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Doomed',
            syncId: const Value('todo-sync'),
          ),
        );
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            triggerTime: DateTime(2030, 1, 1, 8),
            syncId: const Value('rem-sync'),
            parentSyncId: const Value('todo-sync'),
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'todo',
            parentId: todoId,
            filePath: '',
            fileName: 'brief.pdf',
            syncId: const Value('att-sync'),
            parentSyncId: const Value('todo-sync'),
          ),
        );

    await RecordScope.run(
      db,
      (tx) => TodoWriter.permanentDelete(db, tx, todoId),
    );

    final ops = await outboxByRecord();
    expect(ops['todo-sync']!.op, OpType.delete.name);
    expect(
      jsonDecode(ops['todo-sync']!.payloadJson!),
      {'hardDelete': true},
    );
    expect(ops['rem-sync']!.op, OpType.delete.name);
    expect(ops['att-sync']!.op, OpType.delete.name);
    expect(
      ops['tagassoc_todo_todo-sync_tag-sync']!.op,
      OpType.delete.name,
    );
  });

  test('soft and permanent delete terminate on a legacy parent cycle',
      () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final a = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Cycle A',
            syncId: const Value('cycle-a'),
          ),
        );
    final b = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calId,
            summary: 'Cycle B',
            parentId: Value(a),
            syncId: const Value('cycle-b'),
          ),
        );
    await (db.update(db.todos)..where((t) => t.id.equals(a))).write(
      TodosCompanion(parentId: Value(b)),
    );

    await RecordScope.run(
      db,
      (tx) => TodoWriter.softDelete(db, tx, a),
    );
    final softRows = await db.select(db.todos).get();
    expect(softRows, hasLength(2));
    expect(softRows.every((row) => row.deletedAt != null), isTrue);

    await RecordScope.run(
      db,
      (tx) => TodoWriter.permanentDelete(db, tx, a),
    );
    expect(await db.select(db.todos).get(), isEmpty);
    final ops = await outboxByRecord();
    expect(ops['cycle-a']!.op, OpType.delete.name);
    expect(ops['cycle-b']!.op, OpType.delete.name);
  });

  test('permanent event delete enqueues child delete facts', () async {
    final calId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Personal'));
    final tagId = await db
        .into(db.tags)
        .insert(
          TagsCompanion.insert(name: 'work', syncId: const Value('tag-sync')),
        );
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Doomed event',
            startDt: DateTime(2030, 1, 1, 9),
            endDt: DateTime(2030, 1, 1, 10),
            syncId: const Value('event-sync'),
          ),
        );
    await db
        .into(db.eventTags)
        .insert(EventTagsCompanion.insert(eventId: eventId, tagId: tagId));
    await db
        .into(db.reminders)
        .insert(
          RemindersCompanion.insert(
            parentType: 'event',
            parentId: eventId,
            triggerTime: DateTime(2030, 1, 1, 8),
            syncId: const Value('event-rem-sync'),
            parentSyncId: const Value('event-sync'),
          ),
        );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'event',
            parentId: eventId,
            filePath: '',
            fileName: 'agenda.pdf',
            syncId: const Value('event-att-sync'),
            parentSyncId: const Value('event-sync'),
          ),
        );

    await RecordScope.run(
      db,
      (tx) => EventWriter.hardDeleteWithChildren(db, tx, eventId),
    );

    final ops = await outboxByRecord();
    expect(ops['event-sync']!.op, OpType.delete.name);
    expect(ops['event-rem-sync']!.op, OpType.delete.name);
    expect(ops['event-att-sync']!.op, OpType.delete.name);
    expect(
      ops['tagassoc_event_event-sync_tag-sync']!.op,
      OpType.delete.name,
    );
  });
}
