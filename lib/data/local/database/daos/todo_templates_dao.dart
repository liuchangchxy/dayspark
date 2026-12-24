import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/todo_templates_table.dart';

part 'todo_templates_dao.g.dart';

@DriftAccessor(tables: [TodoTemplates])
class TodoTemplatesDao extends DatabaseAccessor<AppDatabase>
    with _$TodoTemplatesDaoMixin {
  TodoTemplatesDao(super.db);

  Stream<List<TodoTemplate>> watchActive() {
    return (select(todoTemplates)
          ..where((t) => t.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.desc(t.updatedAt),
          ]))
        .watch();
  }

  Future<List<TodoTemplate>> listActive() {
    return (select(todoTemplates)
          ..where((t) => t.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.desc(t.updatedAt),
          ]))
        .get();
  }

  /// Every row including soft-deleted ones, for backup export.
  Future<List<TodoTemplate>> listAll() {
    return (select(
      todoTemplates,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
  }

  Future<TodoTemplate?> findById(int id) {
    return (select(
      todoTemplates,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<int> insertRow(TodoTemplatesCompanion row) {
    return into(todoTemplates).insert(row);
  }

  Future<void> updateRow(int id, TodoTemplatesCompanion row) async {
    await (update(
      todoTemplates,
    )..where((t) => t.id.equals(id))).write(row);
  }

  Future<void> softDelete(int id, DateTime at) async {
    await (update(todoTemplates)..where((t) => t.id.equals(id))).write(
      TodoTemplatesCompanion(deletedAt: Value(at), updatedAt: Value(at)),
    );
  }

  Future<void> restore(int id) async {
    await (update(todoTemplates)..where((t) => t.id.equals(id))).write(
      TodoTemplatesCompanion(
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }
}
