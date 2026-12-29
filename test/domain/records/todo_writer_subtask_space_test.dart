import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/writers/todo_writer.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late int calendarId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    calendarId = await db
        .into(db.calendars)
        .insert(CalendarsCompanion.insert(name: 'Work'));
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<int> seed({
    required String summary,
    required String spaceId,
    int? parentId,
  }) =>
      RecordScope.run(
        db,
        (tx) => TodoWriter.create(
          db,
          tx,
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            spaceId: Value(spaceId),
            parentId: Value(parentId),
          ),
        ),
      );

  Future<Todo> read(int id) =>
      (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();

  Future<int> createViaProvider({required int parentId, String? spaceId}) =>
      container.read(createTodoProvider)(
        calendarId: calendarId,
        summary: 'Subtask',
        priority: 0,
        status: 'NEEDS-ACTION',
        parentId: parentId,
        spaceId: spaceId,
      );

  Future<void> expectArgumentError(Future<void> Function() action) async {
    await expectLater(action(), throwsA(isA<ArgumentError>()));
  }

  test('subtasks inherit parent space across consecutive levels', () async {
    final rootId = await seed(summary: 'Project', spaceId: 'dayspark');
    final childId = await createViaProvider(parentId: rootId);
    expect((await read(childId)).spaceId, 'dayspark');

    final grandchildId = await createViaProvider(parentId: childId);
    expect((await read(grandchildId)).spaceId, 'dayspark');
    expect((await read(grandchildId)).parentId, childId);
  });

  test('create rejects explicit spaceId differing from parent space', () async {
    final parentId = await seed(summary: 'Project', spaceId: 'work');
    final create = container.read(createTodoProvider);
    await expectLater(
      create(
        calendarId: calendarId,
        summary: 'Mismatched',
        priority: 0,
        status: 'NEEDS-ACTION',
        parentId: parentId,
        spaceId: personalSpaceSlug,
      ),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.toString(),
          'message',
          contains("A subtask must stay in its parent's space."),
        ),
      ),
    );
    final child = await createViaProvider(parentId: parentId, spaceId: '  work  ');
    expect((await read(child)).spaceId, 'work');
  });

  test('create allows parent with null/blank space as personal', () async {
    final parentId = await RecordScope.run(
      db,
      (tx) => TodoWriter.create(
        db,
        tx,
        TodosCompanion.insert(
          calendarId: calendarId,
          summary: 'Legacy parent',
          spaceId: const Value(null),
        ),
      ),
    );
    final childId = await createViaProvider(parentId: parentId);
    expect((await read(childId)).spaceId, personalSpaceSlug);
  });

  test('updateTodo blocks cross-space moves with active parent or children',
      () async {
    final parentId = await seed(summary: 'Parent', spaceId: 'work');
    final childId = await createViaProvider(parentId: parentId);

    await expectArgumentError(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          parentId,
          TodosCompanion(spaceId: Value(personalSpaceSlug)),
        ),
      ),
    );
    await expectArgumentError(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          childId,
          TodosCompanion(spaceId: Value(personalSpaceSlug)),
        ),
      ),
    );

    expect((await read(parentId)).spaceId, 'work');
    expect((await read(childId)).spaceId, 'work');

    await RecordScope.run(
      db,
      (tx) => TodoWriter.updateTodo(
        db,
        tx,
        childId,
        TodosCompanion(spaceId: const Value('work')),
      ),
    );
    expect((await read(childId)).spaceId, 'work');
  });

  test('updateTodo ignores deleted parent and deleted children', () async {
    final parentId = await seed(summary: 'Parent', spaceId: 'work');
    final childId = await createViaProvider(parentId: parentId);
    final deletedAt = DateTime(2026, 12, 29);

    await (db.update(db.todos)..where((t) => t.id.equals(parentId))).write(
      TodosCompanion(deletedAt: Value(deletedAt)),
    );
    await (db.update(db.todos)..where((t) => t.id.equals(childId))).write(
      TodosCompanion(deletedAt: Value(deletedAt)),
    );

    await RecordScope.run(
      db,
      (tx) => TodoWriter.updateTodo(
        db,
        tx,
        childId,
        TodosCompanion(spaceId: Value(personalSpaceSlug)),
      ),
    );
    expect((await read(childId)).spaceId, personalSpaceSlug);
    expect((await read(parentId)).spaceId, 'work');
  });

  test('updateTodo validates space and prevents cycles when only parentId changes',
      () async {
    final workParent = await seed(summary: 'Work parent', spaceId: 'work');
    final personalTask =
        await seed(summary: 'Personal task', spaceId: personalSpaceSlug);
    final child =
        await seed(summary: 'Child', spaceId: 'work', parentId: workParent);
    final grandchild =
        await seed(summary: 'Grandchild', spaceId: 'work', parentId: child);

    // Cross-space reparent rejected.
    await expectArgumentError(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          personalTask,
          TodosCompanion(parentId: Value(workParent)),
        ),
      ),
    );
    expect((await read(personalTask)).parentId, isNull);

    // Self-parent rejected.
    await expectArgumentError(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          workParent,
          TodosCompanion(parentId: Value(workParent)),
        ),
      ),
    );

    // Reparenting under own descendant rejected.
    await expectArgumentError(
      () => RecordScope.run(
        db,
        (tx) => TodoWriter.updateTodo(
          db,
          tx,
          workParent,
          TodosCompanion(parentId: Value(grandchild)),
        ),
      ),
    );
    expect((await read(workParent)).parentId, isNull);
  });

  test('restore recovers entire trashed ancestor chain and handles cycles',
      () async {
    final root = await seed(summary: 'Root', spaceId: 'work');
    final mid = await seed(summary: 'Mid', spaceId: 'work', parentId: root);
    final leaf = await seed(summary: 'Leaf', spaceId: 'work', parentId: mid);
    final deletedAt = DateTime(2026, 12, 29);

    await (db.update(db.todos)..where((t) => t.id.isIn([root, mid, leaf])))
        .write(TodosCompanion(deletedAt: Value(deletedAt)));

    final restored = await RecordScope.run(
      db,
      (tx) => TodoWriter.restore(db, tx, leaf),
    );
    expect(restored.toSet(), {root, mid, leaf});
    expect(restored.length, 3);
    for (final id in [root, mid, leaf]) {
      expect((await read(id)).deletedAt, isNull);
    }

    // Corrupted cycle: restore must terminate with no duplicate ids.
    await (db.update(db.todos)..where((t) => t.id.equals(root))).write(
      TodosCompanion(parentId: Value(leaf)),
    );
    await (db.update(db.todos)..where((t) => t.id.isIn([root, mid, leaf])))
        .write(TodosCompanion(deletedAt: Value(deletedAt)));

    final cycleRestored = await RecordScope.run(
      db,
      (tx) => TodoWriter.restore(db, tx, leaf),
    );
    expect(cycleRestored.toSet(), {root, mid, leaf});
    expect(cycleRestored.length, 3);
  });
}
