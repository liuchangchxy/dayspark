import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/todos_table.dart';
import '../tables/tags_table.dart';
import '../tables/calendars_table.dart';
import '../../../../domain/services/search_filter.dart';
import '../../../../domain/services/search_relevance.dart';
import '../tables/todo_tags_table.dart';
import '../tables/attachments_table.dart';
import '../tables/reminders_table.dart';

part 'todos_dao.g.dart';

@DriftAccessor(tables: [Todos, TodoTags, Attachments, Reminders, Tags, Calendars])
class TodosDao extends DatabaseAccessor<AppDatabase> with _$TodosDaoMixin {
  TodosDao(super.db);

  Stream<List<Todo>> watchPending() {
    return (select(todos)
          ..where(
            (t) =>
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                t.deletedAt.isNull() &
                t.parentId.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
            (t) => OrderingTerm.asc(t.dueDate),
          ]))
        .watch();
  }

  Future<void> markComplete(int id) {
    return (update(todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        status: const Value('COMPLETED'),
        completedAt: Value(DateTime.now()),
        percentComplete: const Value(100),
        updatedAt: Value(DateTime.now()),
        lastModifiedBy: const Value('human'),
      ),
    );
  }

  Future<void> markIncomplete(int id) {
    return (update(todos)..where((t) => t.id.equals(id))).write(
      TodosCompanion(
        status: const Value('NEEDS-ACTION'),
        completedAt: const Value(null),
        percentComplete: const Value(0),
        updatedAt: Value(DateTime.now()),
        lastModifiedBy: const Value('human'),
      ),
    );
  }

  Stream<List<Todo>> watchCompleted() {
    return (select(todos)
          ..where(
            (t) =>
                t.status.equals('COMPLETED') &
                t.deletedAt.isNull() &
                t.parentId.isNull(),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.completedAt)]))
        .watch();
  }

  Stream<List<Todo>> watchByDueDate(DateTime date) {
    final startOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day)
        : DateTime(date.year, date.month, date.day);
    final endOfDay = date.isUtc
        ? DateTime.utc(date.year, date.month, date.day + 1)
        : DateTime(date.year, date.month, date.day + 1);
    return (select(todos)..where(
          (t) =>
              t.deletedAt.isNull() &
              t.dueDate.isBiggerOrEqualValue(startOfDay) &
              t.dueDate.isSmallerThanValue(endOfDay),
        ))
        .watch();
  }

  Stream<List<Todo>> watchActiveRecurring() {
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                (t.rrule.isNotNull() | t.recurrenceRule.isNotNull()),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .watch();
  }

  Stream<List<Todo>> watchOrdinaryDueBetween(DateTime start, DateTime end) {
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.dueDate.isBiggerOrEqualValue(start) &
                t.dueDate.isSmallerThanValue(end),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
          ]))
        .watch();
  }

  Stream<List<Todo>> watchOrdinaryOverdue(
    DateTime startOfDay, {
    DateTime? earliest,
  }) {
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.isNotIn(const ['COMPLETED', 'CANCELLED']) &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.dueDate.isNotNull() &
                (earliest == null
                    ? t.dueDate.isSmallerThanValue(startOfDay)
                    : t.dueDate.isBiggerOrEqualValue(earliest) &
                          t.dueDate.isSmallerThanValue(startOfDay)),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.dueDate),
            (t) => OrderingTerm.asc(t.priority),
          ]))
        .watch();
  }

  Stream<List<Todo>> watchOrdinaryCompletedOn(DateTime start, DateTime end) {
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.status.equals('COMPLETED') &
                t.rrule.isNull() &
                t.recurrenceRule.isNull() &
                t.completedAt.isBiggerOrEqualValue(start) &
                t.completedAt.isSmallerThanValue(end),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.completedAt)]))
        .watch();
  }

  /// §14.2/§14.3: title, notes, tag name and calendar name all match, and
  /// the order is relevance first — exact title, title prefix, title
  /// contains, tag/calendar, then notes. Within a tier unfinished work comes
  /// first, then the nearest deadline; finished rows sink to the bottom.
  Future<List<Todo>> searchTodos(
    String query, {
    int limit = 100,
    int offset = 0,
    SearchFilter filter = const SearchFilter(),
    DateTime? now,
  }) {
    final pattern = SearchPattern(query);
    if (pattern.needle.isEmpty) return Future.value(const <Todo>[]);
    final range = filter.resolveRange(now ?? DateTime.now());
    final summary = todos.summary.lower();
    final notes = todos.description.lower();
    final tagHit = existsQuery(
      select(todoTags).join([
        innerJoin(tags, tags.id.equalsExp(todoTags.tagId)),
      ])..where(
        todoTags.todoId.equalsExp(todos.id) &
            tags.name.lower().like(pattern.contains, escapeChar: kSearchLikeEscape),
      ),
    );
    final calendarHit = existsQuery(
      select(calendars)..where(
        (c) =>
            todos.calendarId.equalsExp(c.id) &
            c.name.lower().like(
              pattern.contains,
              escapeChar: kSearchLikeEscape,
            ),
      ),
    );
    // Strongest match wins, so the strongest test is applied last: each
    // statement overwrites the rank set by the weaker ones below it.
    var rank = const Variable(SearchTier.notes).iif(
      notes.like(pattern.contains, escapeChar: kSearchLikeEscape),
      const Variable(SearchTier.none),
    );
    rank = const Variable(SearchTier.tagOrCalendar).iif(
      tagHit | calendarHit,
      rank,
    );
    rank = const Variable(SearchTier.titleContains).iif(
      summary.like(pattern.contains, escapeChar: kSearchLikeEscape),
      rank,
    );
    rank = const Variable(SearchTier.titlePrefix).iif(
      summary.like(pattern.prefix, escapeChar: kSearchLikeEscape),
      rank,
    );
    rank = const Variable(SearchTier.exactTitle).iif(
      summary.equals(pattern.needle),
      rank,
    );
    final unfinished = todos.status.isNotIn(const ['COMPLETED', 'CANCELLED']);
    final hasDue = todos.dueDate.isNotNull();
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                (summary.like(pattern.contains, escapeChar: kSearchLikeEscape) |
                    notes.like(pattern.contains, escapeChar: kSearchLikeEscape) |
                    tagHit |
                    calendarHit) &
                _searchFilterCondition(t, filter, range),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(rank),
            (t) => OrderingTerm.desc(unfinished),
            (t) => OrderingTerm.desc(hasDue),
            (t) => OrderingTerm.asc(t.dueDate),
            (t) => OrderingTerm.desc(t.updatedAt),
            // Stable tiebreak: rows inserted in the same second share the
            // default updatedAt, so relevance ties must still be repeatable.
            (t) => OrderingTerm.asc(t.id),
          ])
          ..limit(limit, offset: offset))
        .get();
  }

  Expression<bool> _searchFilterCondition(
    $TodosTable t,
    SearchFilter filter,
    ({DateTime? from, DateTime? to}) range,
  ) {
    Expression<bool> condition = const Constant(true);
    switch (filter.status) {
      case SearchStatusFilter.any:
        break;
      case SearchStatusFilter.open:
        condition = condition & t.status.isNotIn(const ['COMPLETED', 'CANCELLED']);
      case SearchStatusFilter.completed:
        condition = condition & t.status.equals('COMPLETED');
    }
    if (range.from != null) {
      condition = condition & t.dueDate.isBiggerOrEqualValue(range.from!);
    }
    if (range.to != null) {
      condition = condition & t.dueDate.isSmallerThanValue(range.to!);
    }
    if (filter.calendarId != null) {
      condition = condition & t.calendarId.equals(filter.calendarId!);
    }
    if (filter.tagId != null) {
      final tagHit = existsQuery(
        select(todoTags)..where(
          (tt) => tt.todoId.equalsExp(t.id) & tt.tagId.equals(filter.tagId!),
        ),
      );
      condition = condition & tagHit;
    }
    return condition;
  }

  Stream<List<Todo>> watchDeleted() {
    return (select(todos)
          ..where((t) => t.deletedAt.isNotNull())
          ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
        .watch();
  }

  Stream<List<Todo>> watchAllNotDeleted() {
    return (select(todos)
          ..where(
            (t) => t.deletedAt.isNull() & t.parentId.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.status),
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.dueDate),
          ]))
        .watch();
  }

  /// Removes soft-deleted to-dos and their child rows. With [before], only
  /// rows whose `deletedAt` is strictly earlier than [before] are removed;
  /// rows deleted at exactly [before] stay.
  Future<void> emptyTrash({DateTime? before}) async {
    final query = select(todos)..where((t) => t.deletedAt.isNotNull());
    if (before != null) {
      query.where((t) => t.deletedAt.isSmallerThanValue(before));
    }
    final deleted = await query.get();
    final ids = deleted.map((t) => t.id).toList();
    if (ids.isEmpty) return;
    await transaction(() async {
      for (final id in ids) {
        await (delete(todoTags)..where((t) => t.todoId.equals(id))).go();
      }
      await (delete(attachments)..where((t) => t.parentType.equals('todo') & t.parentId.isIn(ids))).go();
      await (delete(reminders)..where((t) => t.parentType.equals('todo') & t.parentId.isIn(ids))).go();
      await (delete(todos)..where((t) => t.id.isIn(ids))).go();
    });
  }

  /// Watch subtasks (non-deleted) for a given parent todo.
  Stream<List<Todo>> watchSubtasks(int parentId) {
    return (select(todos)
          ..where(
            (t) =>
                t.parentId.equals(parentId) & t.deletedAt.isNull(),
          )
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
          ]))
        .watch();
  }

}
