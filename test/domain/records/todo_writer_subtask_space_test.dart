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
}
