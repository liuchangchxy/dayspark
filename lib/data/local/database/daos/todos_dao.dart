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

  static const int _searchInlineIdLimit = 200;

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
  }) async {
    final pattern = SearchPattern(query);
    if (pattern.needle.isEmpty) return const <Todo>[];
    final range = filter.resolveRange(now ?? DateTime.now());

    // Pre-resolve the small calendars/tags tables instead of running
    // correlated EXISTS subqueries twice per todo row (WHERE + ORDER BY).
    final calQuery = selectOnly(calendars)
      ..addColumns([calendars.id])
      ..where(
        calendars.name.like(pattern.contains, escapeChar: kSearchLikeEscape) &
            (filter.calendarId == null
                ? const Constant(true)
                : calendars.id.equals(filter.calendarId!)),
      );
    final matchedCalendarIds = await calQuery
        .map((row) => row.read(calendars.id)!)
        .get();
    final matchedTagIds = await (selectOnly(tags)
          ..addColumns([tags.id])
          ..where(
            tags.name.like(pattern.contains, escapeChar: kSearchLikeEscape),
          ))
        .map((row) => row.read(tags.id)!)
        .get();

    final calendarHit = matchedCalendarIds.isEmpty
        ? null
        : matchedCalendarIds.length == 1
        ? todos.calendarId.equals(matchedCalendarIds.single)
        : matchedCalendarIds.length <= _searchInlineIdLimit
        ? todos.calendarId.isIn(matchedCalendarIds)
        : todos.calendarId.isInQuery(calQuery);
    final tagHit = matchedTagIds.isEmpty
        ? null
        : todos.id.isInQuery(
            selectOnly(todoTags)
              ..addColumns([todoTags.todoId])
              ..where(
                matchedTagIds.length <= _searchInlineIdLimit
                    ? todoTags.tagId.isIn(matchedTagIds)
                    : todoTags.tagId.isInQuery(
                        selectOnly(tags)
                          ..addColumns([tags.id])
                          ..where(
                            tags.name.like(
                              pattern.contains,
                              escapeChar: kSearchLikeEscape,
                            ),
                          ),
                      ),
              ),
          );
    final tagOrCalHit = tagHit == null
        ? calendarHit
        : calendarHit == null
        ? tagHit
        : (calendarHit | tagHit);

    // SQLite's built-in LIKE and COLLATE NOCASE fold ASCII A-Z only, matching
    // asciiLowerCase() and SQLite's built-in lower() without allocating a
    // lowercased copy of every column value during full scans.
    final summary = todos.summary;
    final notes = todos.description;
    final summaryContains = summary.like(
      pattern.contains,
      escapeChar: kSearchLikeEscape,
    );
    final notesContains = notes.like(
      pattern.contains,
      escapeChar: kSearchLikeEscape,
    );

    // WHERE guarantees at least one field matched, so the fallback tier is
    // notes (1). Strongest match wins, so the strongest test is applied last.
    Expression<int> rank = const Variable(SearchTier.notes);
    if (tagOrCalHit != null) {
      rank = const Variable(SearchTier.tagOrCalendar).iif(tagOrCalHit, rank);
    }
    rank = const Variable(SearchTier.titleContains).iif(summaryContains, rank);
    rank = const Variable(SearchTier.titlePrefix).iif(
      summary.like(pattern.prefix, escapeChar: kSearchLikeEscape),
      rank,
    );
    rank = const Variable(SearchTier.exactTitle).iif(
      summary.collate(Collate.noCase).equals(pattern.needle),
      rank,
    );

    // Evaluate cheap integer predicates before full-text LIKE scans so high-hit
    // calendar/tag queries short-circuit immediately.
    var matchCondition = summaryContains | notesContains;
    if (tagOrCalHit != null) {
      matchCondition = tagOrCalHit | matchCondition;
    }

    final unfinished = todos.status.isNotIn(const ['COMPLETED', 'CANCELLED']);
    final hasDue = todos.dueDate.isNotNull();
    return (select(todos)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                matchCondition &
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
      condition =
          condition &
          t.id.isInQuery(
            selectOnly(todoTags)
              ..addColumns([todoTags.todoId])
              ..where(todoTags.tagId.equals(filter.tagId!)),
          );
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

  /// Watches every non-deleted todo across all hierarchy levels (roots and
  /// nested subtasks). Existing top-level queries ([watchPending],
  /// [watchCompleted], [watchAllNotDeleted]) keep their `parentId.isNull()`
  /// semantics unchanged.
  Stream<List<Todo>> watchAllIncludingSubtasks() {
    return (select(todos)
          ..where((t) => t.deletedAt.isNull())
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.priority),
            (t) => OrderingTerm.asc(t.dueDate),
            (t) => OrderingTerm.asc(t.id),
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
