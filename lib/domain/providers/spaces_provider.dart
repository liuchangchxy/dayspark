import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/sync/sync_outbox.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';

/// All live spaces, built-ins first in their fixed order.
final spacesProvider = StreamProvider<List<SpaceRecord>>((ref) {
  final db = ref.watch(databaseProvider);
  return (db.select(
    db.spaces,
  )..where((t) => t.deletedAt.isNull())..orderBy([
      (t) => OrderingTerm.asc(t.sortOrder),
      (t) => OrderingTerm.asc(t.id),
    ])).watch();
});

typedef SpaceDraft = ({String name, String? slug, String? description});

String _generatedSlug() {
  const uuid = Uuid();
  return 'project-${uuid.v4().substring(0, 8)}';
}

/// Human-only project-space creation. Agents never get a write path here.
final createSpaceProvider =
    Provider<Future<int> Function(SpaceDraft draft, {String? color})>((ref) {
  final db = ref.read(databaseProvider);
  return (draft, {color}) async {
    final name = draft.name.trim();
    if (name.isEmpty) {
      throw ArgumentError('Space name must not be empty.');
    }
    final rawSlug = draft.slug?.trim() ?? '';
    final slug = rawSlug.isEmpty
        ? (normalizeSpaceSlug(name) ?? _generatedSlug())
        : normalizeSpaceSlug(rawSlug);
    if (slug == null) {
      throw ArgumentError('Space slug must contain letters or digits.');
    }
    if (isBuiltInSpaceSlug(slug)) {
      throw ArgumentError('Space slug "$slug" is reserved.');
    }
    final existing = await (db.select(
      db.spaces,
    )..where((t) => t.slug.equals(slug))).getSingleOrNull();
    if (existing != null) {
      throw ArgumentError('Space slug "$slug" is already in use.');
    }
    final now = DateTime.now();
    final id = await db.transaction(() async {
      final id = await db
          .into(db.spaces)
          .insert(
            SpacesCompanion.insert(
              slug: slug,
              name: name,
              description: Value(
                draft.description?.trim().isEmpty == true
                    ? null
                    : draft.description?.trim(),
              ),
              kind: const Value(spaceKindProject),
              color: Value(color ?? '#5F7183'),
              sortOrder: const Value(2),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await SyncOutbox.enqueueUpsert(db, RecordType.space, id);
      return id;
    });
    return id;
  };
});

/// Human-only rename/recolour of a project space. Slug stays stable.
final updateSpaceProvider =
    Provider<
      Future<void> Function(
        int id, {
        required String name,
        String? description,
        String? color,
      })
    >((ref) {
      final db = ref.read(databaseProvider);
      return (int id, {required String name, description, color}) async {
        final row = await (db.select(
          db.spaces,
        )..where((t) => t.id.equals(id))).getSingleOrNull();
        if (row == null) throw StateError('Space $id does not exist.');
        if (isBuiltInSpaceSlug(row.slug) || row.kind != spaceKindProject) {
          throw StateError('Built-in spaces cannot be renamed or deleted.');
        }
        final trimmed = name.trim();
        if (trimmed.isEmpty) {
          throw ArgumentError('Space name must not be empty.');
        }
        await db.transaction(() async {
          await (db.update(db.spaces)..where((t) => t.id.equals(id))).write(
            SpacesCompanion(
              name: Value(trimmed),
              description: Value(
                description == null || description.trim().isEmpty
                    ? null
                    : description.trim(),
              ),
              color: Value(color ?? row.color),
              updatedAt: Value(DateTime.now()),
            ),
          );
          await SyncOutbox.enqueueUpsert(db, RecordType.space, id);
        });
      };
    });

/// Human-only delete: tasks in the project move back to the personal space
/// rather than being deleted, then the space record is tombstoned.
final deleteSpaceProvider = Provider<Future<int> Function(int id)>((ref) {
  final db = ref.read(databaseProvider);
  return (int id) async {
    final row = await (db.select(
      db.spaces,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return 0;
    if (isBuiltInSpaceSlug(row.slug) || row.kind != spaceKindProject) {
      throw StateError('Built-in spaces cannot be deleted.');
    }
    return db.transaction(() async {
      final targets = await SyncOutbox.captureDeletes(db, RecordType.space, [
        id,
      ]);
      final todos = await (db.select(
        db.todos,
      )..where((t) => t.spaceId.equals(row.slug))).get();
      final now = DateTime.now();
      for (final todo in todos) {
        await (db.update(db.todos)..where((t) => t.id.equals(todo.id))).write(
          TodosCompanion(
            spaceId: const Value(personalSpaceSlug),
            updatedAt: Value(now),
            lastModifiedBy: const Value('human'),
          ),
        );
        await SyncOutbox.enqueueUpsert(db, RecordType.todo, todo.id);
      }
      await (db.delete(db.spaces)..where((t) => t.id.equals(id))).go();
      await SyncOutbox.enqueueDeletes(db, targets);
      return todos.length;
    });
  };
});
