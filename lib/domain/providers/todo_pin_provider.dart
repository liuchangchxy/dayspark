import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/local/database/app_database.dart';
import '../records/record_scope.dart';
import '../records/writers/todo_writer.dart';
import 'database_provider.dart';
import 'todo_pin.dart';

/// Which edge a to-do is pinned to. `null` clears the pin.
enum TodoPinPosition { top, bottom }

/// Pins [id] to the top or bottom of its list group, or clears the pin when
/// [position] is null. The pin lives in the synced `sortOrder` column, so the
/// write goes through [TodoWriter.updateTodo] and the normal outbox.
final setTodoPinProvider =
    Provider<Future<void> Function(int id, TodoPinPosition? position)>((ref) {
      final db = ref.read(databaseProvider);
      return (int id, TodoPinPosition? position) =>
          RecordScope.run(db, (tx) async {
            final all = await (db.select(
              db.todos,
            )..where((t) => t.deletedAt.isNull())).get();
            final order = switch (position) {
              TodoPinPosition.top => nextTodoPinTopSortOrder(all),
              TodoPinPosition.bottom => nextTodoPinBottomSortOrder(all),
              null => nextTodoMiddleSortOrder(all),
            };
            await TodoWriter.updateTodo(
              db,
              tx,
              id,
              TodosCompanion(
                sortOrder: Value(order),
                updatedAt: Value(DateTime.now()),
              ),
            );
          });
    });

/// Pins several selected to-dos in one transaction. [ids] keep their given
/// order at the edge: the first id ends up closest to the edge.
final setTodosPinProvider =
    Provider<
      Future<void> Function(List<int> ids, TodoPinPosition? position)
    >((ref) {
      final db = ref.read(databaseProvider);
      return (List<int> ids, TodoPinPosition? position) =>
          RecordScope.run(db, (tx) async {
            if (ids.isEmpty) return;
            final all = await (db.select(
              db.todos,
            )..where((t) => t.deletedAt.isNull())).get();
            var nextTop = nextTodoPinTopSortOrder(all);
            var nextBottom = nextTodoPinBottomSortOrder(all);
            var nextMiddle = nextTodoMiddleSortOrder(all);
            final now = DateTime.now();
            for (final id in ids) {
              final order = switch (position) {
                TodoPinPosition.top => nextTop--,
                TodoPinPosition.bottom => nextBottom++,
                null => nextMiddle++,
              };
              await TodoWriter.updateTodo(
                db,
                tx,
                id,
                TodosCompanion(
                  sortOrder: Value(order),
                  updatedAt: Value(now),
                ),
              );
            }
          });
    });

/// Persists the custom order for the unpinned rows of one list group: the
/// first id gets sortOrder 0, the next 1, and so on. Pinned rows keep their
/// edge bands and are never part of [orderedIds].
final reorderTodosProvider =
    Provider<Future<void> Function(List<int> orderedIds)>((ref) {
      final db = ref.read(databaseProvider);
      return (List<int> orderedIds) => RecordScope.run(db, (tx) async {
        final now = DateTime.now();
        for (var index = 0; index < orderedIds.length; index++) {
          await TodoWriter.updateTodo(
            db,
            tx,
            orderedIds[index],
            TodosCompanion(
              sortOrder: Value(index),
              updatedAt: Value(now),
            ),
          );
        }
      });
    });
