import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/spaces_provider.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });

  Future<List<SpaceRecord>> readSpaces() async {
    await Future<void>.delayed(Duration.zero);
    return container.read(spacesProvider.future);
  }

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('seeds built-in personal and shared spaces only', () async {
    final spaces = await readSpaces();
    expect(spaces.map((space) => space.slug), ['personal', 'shared']);
    expect(spaces.map((space) => space.kind), ['personal', 'shared']);
  });

  test('creates, renames and syncs a project space', () async {
    final create = container.read(createSpaceProvider);
    final id = await create(
      (name: 'DaySpark App', slug: 'DaySpark App', description: 'Main app'),
      color: '#123456',
    );
    var spaces = await readSpaces();
    final created = spaces.firstWhere((space) => space.id == id);
    expect(created.slug, 'dayspark-app');
    expect(created.name, 'DaySpark App');
    expect(created.description, 'Main app');
    expect(created.color, '#123456');
    expect(created.kind, 'project');
    expect(created.syncId, isNotNull);

    final createOp = (await db.select(db.syncOutbox).get()).single;
    expect(createOp.type, 'space');
    expect(createOp.op, 'upsert');
    final payload = jsonDecode(createOp.payloadJson!) as Map<String, dynamic>;
    expect(payload['slug'], 'dayspark-app');
    expect(payload['name'], 'DaySpark App');

    await container.read(updateSpaceProvider)(
      id,
      name: 'DaySpark Desktop',
      description: 'Renamed',
      color: '#654321',
    );
    spaces = await readSpaces();
    final updated = spaces.firstWhere((space) => space.id == id);
    expect(updated.slug, 'dayspark-app', reason: 'slug is the stable identity');
    expect(updated.name, 'DaySpark Desktop');
    expect(updated.description, 'Renamed');
    expect(updated.color, '#654321');
    final updateOp = (await db.select(db.syncOutbox).get()).single;
    expect(updateOp.op, 'upsert');
  });

  test('rejects blank names, reserved and duplicate slugs', () async {
    final create = container.read(createSpaceProvider);
    await expectLater(
      create((name: '   ', slug: null, description: null)),
      throwsArgumentError,
    );
    await expectLater(
      create((name: 'Personal clone', slug: 'personal', description: null)),
      throwsArgumentError,
    );
    await create((name: 'DaySpark', slug: null, description: null));
    await expectLater(
      create((name: 'Duplicate', slug: 'dayspark', description: null)),
      throwsArgumentError,
    );
  });

  test('built-in spaces cannot be renamed or deleted', () async {
    final spaces = await readSpaces();
    final personal = spaces.firstWhere((space) => space.slug == 'personal');
    await expectLater(
      container.read(updateSpaceProvider)(
        personal.id,
        name: 'Mine',
        description: null,
        color: null,
      ),
      throwsStateError,
    );
    await expectLater(
      container.read(deleteSpaceProvider)(personal.id),
      throwsStateError,
    );
  });

  test('deleting a project space moves tasks back to personal and tombstones it', () async {
    final id = await container.read(createSpaceProvider)(
      (name: 'DaySpark', slug: null, description: null),
    );
    final todoId = await db.into(db.todos).insert(
      TodosCompanion.insert(
        calendarId: 1,
        summary: 'Project task',
        spaceId: const Value('dayspark'),
        createdBy: const Value('human'),
        lastModifiedBy: const Value('human'),
      ),
    );
    final moved = await container.read(deleteSpaceProvider)(id);
    expect(moved, 1);

    final todo = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(todoId))).getSingle();
    expect(todo.spaceId, 'personal');
    expect(todo.lastModifiedBy, 'human');
    expect(
      await (db.select(db.spaces)..where((s) => s.id.equals(id))).get(),
      isEmpty,
    );
    final ops = await db.select(db.syncOutbox).get();
    expect(ops.where((op) => op.type == 'todo' && op.op == 'upsert'), hasLength(1));
    expect(ops.where((op) => op.type == 'space' && op.op == 'delete'), hasLength(1));
  });
}
