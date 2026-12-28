import 'package:drift/drift.dart';
import '../app_database.dart';
import '../tables/events_table.dart';
import '../tables/event_tags_table.dart';
import '../tables/tags_table.dart';
import '../tables/calendars_table.dart';
import '../../../../domain/services/search_filter.dart';
import '../../../../domain/services/search_relevance.dart';
import '../tables/reminders_table.dart';
import '../tables/attachments_table.dart';

part 'events_dao.g.dart';

@DriftAccessor(tables: [Events, EventTags, Reminders, Attachments, Tags, Calendars])
class EventsDao extends DatabaseAccessor<AppDatabase> with _$EventsDaoMixin {
  EventsDao(super.db);

  Stream<List<Event>> watchByDateRange(DateTime start, DateTime end) {
    return (select(events)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                t.startDt.isSmallerThanValue(end) &
                t.endDt.isBiggerThanValue(start),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.startDt)]))
        .watch();
  }

  Stream<List<Event>> watchEventCandidates(DateTime start, DateTime end) {
    return (select(events)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                ((t.startDt.isSmallerThanValue(end) &
                        t.endDt.isBiggerThanValue(start)) |
                    (t.rrule.isNotNull() & t.rrule.isNotValue(''))),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.startDt)]))
        .watch();
  }

  Future<List<Event>> getEventCandidates(DateTime start, DateTime end) {
    return (select(events)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                ((t.startDt.isSmallerThanValue(end) &
                        t.endDt.isBiggerThanValue(start)) |
                    (t.rrule.isNotNull() & t.rrule.isNotValue(''))),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.startDt)]))
        .get();
  }

  static const int _searchInlineIdLimit = 200;

  /// §14.2/§14.3: event title, notes, location, tag name and calendar name
  /// all match; relevance runs exact title → prefix → contains → tag/calendar
  /// → location → notes, then the nearest start within a tier.
  Future<List<Event>> searchEvents(
    String query, {
    int limit = 100,
    int offset = 0,
    SearchFilter filter = const SearchFilter(),
    DateTime? now,
  }) async {
    final pattern = SearchPattern(query);
    if (pattern.needle.isEmpty) return const <Event>[];
    // Events carry no completion state, so a status filter leaves them out.
    if (filter.status != SearchStatusFilter.any) return const <Event>[];
    final range = filter.resolveRange(now ?? DateTime.now());

    // Pre-resolve the small calendars/tags tables instead of running
    // correlated EXISTS subqueries twice per event row (WHERE + ORDER BY).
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
        ? events.calendarId.equals(matchedCalendarIds.single)
        : matchedCalendarIds.length <= _searchInlineIdLimit
        ? events.calendarId.isIn(matchedCalendarIds)
        : events.calendarId.isInQuery(calQuery);
    final tagHit = matchedTagIds.isEmpty
        ? null
        : events.id.isInQuery(
            selectOnly(eventTags)
              ..addColumns([eventTags.eventId])
              ..where(
                matchedTagIds.length <= _searchInlineIdLimit
                    ? eventTags.tagId.isIn(matchedTagIds)
                    : eventTags.tagId.isInQuery(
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
    final summary = events.summary;
    final notes = events.description;
    final location = events.location;
    final summaryContains = summary.like(
      pattern.contains,
      escapeChar: kSearchLikeEscape,
    );
    final locationContains = location.like(
      pattern.contains,
      escapeChar: kSearchLikeEscape,
    );
    final notesContains = notes.like(
      pattern.contains,
      escapeChar: kSearchLikeEscape,
    );

    // WHERE guarantees at least one field matched, so the fallback tier is
    // notes (1). Strongest match wins, so the strongest test is applied last.
    var rank = const Variable(SearchTier.location).iif(
      locationContains,
      const Variable(SearchTier.notes),
    );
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
    var matchCondition = summaryContains | locationContains | notesContains;
    if (tagOrCalHit != null) {
      matchCondition = tagOrCalHit | matchCondition;
    }

    return (select(events)
          ..where(
            (t) =>
                t.deletedAt.isNull() &
                matchCondition &
                _searchFilterCondition(t, filter, range),
          )
          ..orderBy([
            (t) => OrderingTerm.desc(rank),
            (t) => OrderingTerm.asc(t.startDt),
            (t) => OrderingTerm.desc(t.updatedAt),
            // Stable tiebreak for rows sharing the same updatedAt second.
            (t) => OrderingTerm.asc(t.id),
          ])
          ..limit(limit, offset: offset))
        .get();
  }

  Expression<bool> _searchFilterCondition(
    $EventsTable t,
    SearchFilter filter,
    ({DateTime? from, DateTime? to}) range,
  ) {
    Expression<bool> condition = const Constant(true);
    if (range.from != null) {
      condition = condition & t.startDt.isBiggerOrEqualValue(range.from!);
    }
    if (range.to != null) {
      condition = condition & t.startDt.isSmallerThanValue(range.to!);
    }
    if (filter.calendarId != null) {
      condition = condition & t.calendarId.equals(filter.calendarId!);
    }
    if (filter.tagId != null) {
      condition =
          condition &
          t.id.isInQuery(
            selectOnly(eventTags)
              ..addColumns([eventTags.eventId])
              ..where(eventTags.tagId.equals(filter.tagId!)),
          );
    }
    return condition;
  }

  Stream<List<Event>> watchDeletedEvents() {
    return (select(events)
          ..where((t) => t.deletedAt.isNotNull())
          ..orderBy([(t) => OrderingTerm.desc(t.deletedAt)]))
        .watch();
  }

  Future<void> restoreEvent(int id) {
    return (update(events)..where((t) => t.id.equals(id))).write(
      EventsCompanion(
        // Value(null) is required: absent columns are skipped on update.
        deletedAt: const Value(null),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> hardDeleteEventWithChildren(int id) async {
    await transaction(() async {
      // Child tables first: event_tags references events by FK.
      await (delete(eventTags)..where((t) => t.eventId.equals(id))).go();
      await (delete(
        attachments,
      )..where((t) => t.parentType.equals('event') & t.parentId.equals(id)))
          .go();
      await (delete(
        reminders,
      )..where((t) => t.parentType.equals('event') & t.parentId.equals(id)))
          .go();
      await (delete(events)..where((t) => t.id.equals(id))).go();
    });
  }

  /// Removes soft-deleted events and their child rows. With [before], only
  /// rows whose `deletedAt` is strictly earlier than [before] are removed;
  /// rows deleted at exactly [before] stay.
  Future<void> emptyEventTrash({DateTime? before}) async {
    final query = select(events)..where((t) => t.deletedAt.isNotNull());
    if (before != null) {
      query.where((t) => t.deletedAt.isSmallerThanValue(before));
    }
    final deleted = await query.get();
    final ids = deleted.map((e) => e.id).toList();
    if (ids.isEmpty) return;
    await transaction(() async {
      await (delete(eventTags)..where((t) => t.eventId.isIn(ids))).go();
      await (delete(
        attachments,
      )..where((t) => t.parentType.equals('event') & t.parentId.isIn(ids)))
          .go();
      await (delete(
        reminders,
      )..where((t) => t.parentType.equals('event') & t.parentId.isIn(ids)))
          .go();
      await (delete(events)..where((t) => t.id.isIn(ids))).go();
    });
  }
}
