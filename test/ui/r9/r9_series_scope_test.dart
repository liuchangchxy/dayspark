import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/attachments_provider.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/todo_occurrence.dart';
import 'package:dayspark/domain/records/todo_recurrence.dart';
import 'package:dayspark/domain/records/todo_series.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/domain/records/writers/task_instance_writer.dart';
import 'package:dayspark/domain/services/attachment_service.dart';
import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R9.1 §13.5 (R10 P0-1): editing and deleting a recurring to-do must offer
/// every scope, persist the chosen one without materializing occurrences, and
/// keep completed history intact.
void main() {
  DateTime today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<Todo> readTodo(AppDatabase db, int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<void> openOccurrenceDetail(
    WidgetTester tester,
    AppDatabase db,
    int id,
    String occurrenceId,
  ) async {
    await updateR9Query(tester, db, {
      'tab': '2',
      'open': 'todo',
      'id': '$id',
      'occurrence': occurrenceId,
    }, locale: const Locale('en'));
    await tester.pumpAndSettle();
  }

  Future<void> editTitleFromOccurrence(
    WidgetTester tester,
    String title,
  ) async {
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, title);
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
  }

  Future<({int id, Todo todo, List<TodoOccurrence> occurrences})>
  seedDaily(WidgetTester tester, AppDatabase db) async {
    final day = today();
    final id = await seedRecurringTodo(
      db,
      summary: 'Stand-up',
      start: day.add(const Duration(hours: 9)),
    );
    final todo = await readTodo(db, id);
    final occurrences = expandTodoOccurrences(
      todo,
      startInclusive: day,
      endExclusive: day.add(const Duration(days: 7)),
    ).occurrences;
    return (id: id, todo: todo, occurrences: occurrences);
  }

  r9TestWidgets('this occurrence only splits it out and keeps the series', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'team'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: seeded.id, tagId: tagId));
    final target = seeded.occurrences[2];

    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await editTitleFromOccurrence(tester, 'Stand-up (lead only)');

    expect(find.text('Which occurrences?'), findsOneWidget);
    expect(find.text('This and following'), findsOneWidget);
    expect(find.text('Entire series'), findsOneWidget);
    await tester.tap(find.text('This occurrence only'));
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(2));
    final series = await readTodo(db, seeded.id);
    expect(series.summary, 'Stand-up');
    expect(series.rrule, 'FREQ=DAILY;COUNT=7');
    final single = todos.firstWhere((row) => row.id != seeded.id);
    expect(single.summary, 'Stand-up (lead only)');
    expect(single.rrule, isNull);
    expect(single.dueDate!.millisecondsSinceEpoch,
        target.resolvedStartInstant!.toLocal().millisecondsSinceEpoch);
    final state = await (db.select(db.taskInstanceStates)..where(
          (row) =>
              row.todoSyncId.equals(seeded.todo.syncId!) &
              row.occurrenceId.equals(target.occurrenceId),
        ))
        .getSingle();
    expect(state.status, 'skipped');
    // The form's tags follow the edit onto the single record.
    final tags = await (db.select(
      db.todoTags,
    )..where((row) => row.todoId.equals(single.id))).get();
    expect(tags.map((row) => row.tagId), [tagId]);
  });

  r9TestWidgets('this and following cuts the series and starts a new one', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];

    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await editTitleFromOccurrence(tester, 'Stand-up (new time)');
    await tester.tap(find.text('This and following'));
    await tester.pumpAndSettle();

    final old = await readTodo(db, seeded.id);
    expect(old.summary, 'Stand-up');
    final oldSpec = TodoRecurrence.fromTodo(old).spec!;
    expect(oldSpec.rule.count, isNull);
    expect(oldSpec.rule.until, isNotNull);
    expect(
      lastOccurrence(oldSpec)?.occurrenceId.value,
      seeded.occurrences[1].occurrenceId,
    );

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(2));
    final fresh = todos.firstWhere((row) => row.id != seeded.id);
    expect(fresh.summary, 'Stand-up (new time)');
    final freshSpec = TodoRecurrence.fromTodo(fresh).spec!;
    expect(freshSpec.rule.count, 5);
    expect(
      freshSpec.anchor.value.canonical,
      OccurrenceId.parse(target.occurrenceId).nominal.canonical,
    );
    expect(occurrenceForId(freshSpec, target.occurrenceId), isNotNull);
  });

  Future<void> verifyScopedCopies(WidgetTester tester, String scopeLabel) async {
    final bytes = Uint8List.fromList(<int>[1, 2, 3]);
    final overrides = [
      loadAttachmentBytesProvider.overrideWithValue((_) async => bytes),
      insertAttachmentRowProvider.overrideWith((ref) {
        return (tx, {
          required parentType,
          required parentId,
          required fileName,
          mimeType,
          required data,
          required onFileWritten,
        }) async {
          final database = ref.read(databaseProvider);
          final id = await database
              .into(database.attachments)
              .insert(
                AttachmentsCompanion.insert(
                  parentType: parentType,
                  parentId: parentId,
                  filePath: '',
                  fileName: fileName,
                  fileSize: Value(data.length),
                  mimeType: Value(mimeType),
                ),
              );
          return AttachmentStage(id: id, filePath: null);
        };
      }),
    ];
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
      overrides: overrides,
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];
    await RecordScope.run(
      db,
      (tx) => ReminderWriter.add(
        db,
        tx,
        parentType: 'todo',
        parentId: seeded.id,
        triggerTime: seeded.todo.dueDate!.subtract(const Duration(hours: 1)),
      ),
    );
    await db
        .into(db.attachments)
        .insert(
          AttachmentsCompanion.insert(
            parentType: 'todo',
            parentId: seeded.id,
            filePath: '',
            fileName: 'brief.pdf',
            fileSize: const Value(3),
          ),
        );
    await tester.pumpAndSettle();

    await updateR9Query(
      tester,
      db,
      {
        'tab': '2',
        'open': 'todo',
        'id': '${seeded.id}',
        'occurrence': target.occurrenceId,
      },
      locale: const Locale('en'),
      overrides: overrides,
    );
    await tester.pumpAndSettle();
    await editTitleFromOccurrence(tester, 'Stand-up (edited)');
    await tester.tap(find.text(scopeLabel));
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    final fresh = todos.firstWhere((row) => row.id != seeded.id);
    final reminders = await (db.select(db.reminders)..where(
          (row) => row.parentType.equals('todo') & row.parentId.equals(fresh.id),
        ))
        .get();
    expect(reminders, hasLength(1));
    expect(reminders.single.offsetSeconds, 3600);
    expect(
      reminders.single.triggerTime,
      fresh.dueDate!.subtract(const Duration(hours: 1)),
    );
    final attachments = await (db.select(db.attachments)..where(
          (row) => row.parentType.equals('todo') & row.parentId.equals(fresh.id),
        ))
        .get();
    expect(attachments, hasLength(1));
    expect(attachments.single.fileName, 'brief.pdf');
  }

  r9TestWidgets('this occurrence keeps relative reminder offset and attachments', (
    tester,
  ) async {
    await verifyScopedCopies(tester, 'This occurrence only');
  });

  r9TestWidgets(
    'this and following keeps relative reminder offset and attachments',
    (tester) async {
      await verifyScopedCopies(tester, 'This and following');
    },
  );

  r9TestWidgets('a completed occurrence hides skip and keeps its history', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: seeded.id,
        occurrenceId: target.occurrenceId,
        completed: true,
      ),
    );
    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    expect(find.text('Skip this occurrence'), findsNothing);
    expect(find.text('Delete this and following'), findsNothing);

    await expectLater(
      RecordScope.run(
        db,
        (tx) => TaskInstanceWriter.setSkipped(
          db,
          tx,
          todoId: seeded.id,
          occurrenceId: target.occurrenceId,
          skipped: true,
        ),
      ),
      throwsA(isA<StateError>()),
    );
    final state = await (db.select(db.taskInstanceStates)..where(
          (row) =>
              row.todoSyncId.equals(seeded.todo.syncId!) &
              row.occurrenceId.equals(target.occurrenceId),
        ))
        .getSingle();
    expect(state.status, 'completed');
  });

  r9TestWidgets('entire series edits the series row from the occurrence', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];

    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await editTitleFromOccurrence(tester, 'Stand-up (all)');
    await tester.tap(find.text('Entire series'));
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(1));
    expect(todos.single.summary, 'Stand-up (all)');
    // The rule itself did not change, so the row keeps its canonical rule.
    expect(todos.single.rrule, 'FREQ=DAILY;COUNT=7');
    expect(await db.select(db.taskInstanceStates).get(), isEmpty);
  });

  r9TestWidgets('a completed occurrence cannot be edited alone', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: seeded.id,
        occurrenceId: target.occurrenceId,
        completed: true,
      ),
    );

    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await editTitleFromOccurrence(tester, 'Stand-up (history)');
    expect(
      find.text(
        'This occurrence is completed; its record is history and cannot be '
        'edited alone.',
      ),
      findsOneWidget,
    );
    // Tapping the disabled choice keeps the dialog open.
    await tester.tap(find.text('This occurrence only'));
    await tester.pumpAndSettle();
    expect(find.text('Which occurrences?'), findsOneWidget);

    await tester.tap(find.text('Entire series'));
    await tester.pumpAndSettle();
    final series = await readTodo(db, seeded.id);
    expect(series.summary, 'Stand-up (history)');
    final state = await (db.select(db.taskInstanceStates)..where(
          (row) =>
              row.todoSyncId.equals(series.syncId!) &
              row.occurrenceId.equals(target.occurrenceId),
        ))
        .getSingle();
    expect(state.status, 'completed');
  });

  r9TestWidgets('deleting this and following cuts the rule before the target', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final seeded = await seedDaily(tester, db);
    final target = seeded.occurrences[2];

    await openOccurrenceDetail(tester, db, seeded.id, target.occurrenceId);
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    expect(find.text('Delete this and following'), findsOneWidget);
    expect(find.text('End series (keep history)'), findsOneWidget);
    await tester.tap(find.text('Delete this and following').last);
    await tester.pumpAndSettle();

    expect(find.text('Delete this and following?'), findsOneWidget);
    await tester.tap(find.text('Delete this and following').last);
    await tester.pumpAndSettle();

    final series = await readTodo(db, seeded.id);
    expect(series.deletedAt, isNull);
    final spec = TodoRecurrence.fromTodo(series).spec!;
    expect(spec.rule.count, isNull);
    expect(
      lastOccurrence(spec)?.occurrenceId.value,
      seeded.occurrences[1].occurrenceId,
    );
  });

  r9TestWidgets('ending a series keeps completed history and stops the rule', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'tab': '2'},
    );
    final day = today();
    final start = day.subtract(const Duration(days: 3));
    final startAtNine = DateTime(
      start.year,
      start.month,
      start.day,
      9,
    );
    final id = await seedRecurringTodo(
      db,
      summary: 'Nightly review',
      start: startAtNine,
      rrule: 'FREQ=DAILY;COUNT=10',
    );
    final todo = await readTodo(db, id);
    final past = expandTodoOccurrences(
      todo,
      startInclusive: start,
      endExclusive: day,
    ).occurrences;
    final completed = past.last;
    await RecordScope.run(
      db,
      (tx) => TaskInstanceWriter.setCompletion(
        db,
        tx,
        todoId: id,
        occurrenceId: completed.occurrenceId,
        completed: true,
      ),
    );

    await updateR9Query(tester, db, {
      'tab': '2',
      'open': 'todo',
      'id': '$id',
    }, locale: const Locale('en'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz).last);
    await tester.pumpAndSettle();
    expect(find.text('Skip this occurrence'), findsNothing);
    expect(find.text('Delete whole series'), findsOneWidget);
    await tester.tap(find.text('End series (keep history)').last);
    await tester.pumpAndSettle();
    expect(find.text('End this series?'), findsOneWidget);
    await tester.tap(find.text('End series (keep history)').last);
    await tester.pumpAndSettle();

    final series = await readTodo(db, id);
    expect(series.deletedAt, isNull);
    final spec = TodoRecurrence.fromTodo(series).spec!;
    expect(spec.rule.count, isNull);
    expect(spec.rule.until, isNotNull);
    expect(
      lastOccurrence(spec)?.occurrenceId.value,
      completed.occurrenceId,
    );
    final state = await (db.select(db.taskInstanceStates)..where(
          (row) =>
              row.todoSyncId.equals(series.syncId!) &
              row.occurrenceId.equals(completed.occurrenceId),
        ))
        .getSingle();
    expect(state.status, 'completed');
  });

  r9TestWidgets('a series about to end shows the hint and can be extended', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'tab': '2'},
    );
    final tomorrow = today().add(const Duration(days: 1, hours: 9));
    final id = await seedRecurringTodo(
      db,
      summary: 'Short series',
      start: tomorrow,
      rrule: 'FREQ=DAILY;COUNT=2',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2 left'), findsWidgets);

    await tester.tap(find.text('Short series').first);
    await tester.pumpAndSettle();
    expect(find.text('Extend'), findsOneWidget);
    await tester.tap(find.text('Extend'));
    await tester.pumpAndSettle();

    final spec = TodoRecurrence.fromTodo(await readTodo(db, id)).spec!;
    expect(spec.rule.count, 5);
    expect(find.textContaining('Extended by 3'), findsOneWidget);
    expect(find.text('Extend'), findsNothing);
  });

  r9TestWidgets('Today caps one series at two missed rows and says how many '
      'it hid', (tester) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final start = today().subtract(const Duration(days: 4));
    await seedRecurringTodo(
      db,
      summary: 'Steady',
      start: DateTime(start.year, start.month, start.day, 23),
      rrule: 'FREQ=DAILY;COUNT=30',
    );
    await tester.pumpAndSettle();
    // Four missed occurrences: two rows, two folded into "2 more".
    expect(find.text('Steady'), findsAtLeastNWidgets(2));
    expect(find.text('2 more'), findsOneWidget);
  });
}
