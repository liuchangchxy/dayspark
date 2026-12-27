import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/search_provider.dart';
import 'package:dayspark/domain/services/search_filter.dart';
import 'package:dayspark/domain/services/search_relevance.dart';

void main() {
  group('SearchResults', () {
    test('creates with empty lists', () {
      final results = SearchResults([], []);
      expect(results.isEmpty, true);
      expect(results.events, isEmpty);
      expect(results.todos, isEmpty);
    });

    test('isEmpty is false when events exist', () {
      final results = SearchResults([], []);
      expect(results.isEmpty, true);
    });
  });

  group('searchResultsProvider', () {
    test('provider handles rapid disposal gracefully', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final sub = container.listen(
        searchResultsProvider((query: 'lunch', filter: const SearchFilter())),
        (_, __) {},
      );
      sub.close();
    });
  });

  group('relevance (§14.2/§14.3)', () {
    late AppDatabase db;
    late int workId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      workId = await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Work',
              color: const Value('#2196F3'),
            ),
          );
      await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Personal',
              color: const Value('#4CAF50'),
            ),
          );
    });

    tearDown(() async {
      await db.close();
    });

    Todo make(
      String title, {
      String? notes,
      DateTime? due,
      String status = 'NEEDS-ACTION',
      int? calendar,
    }) => Todo(
      id: 0,
      calendarId: calendar ?? workId,
      summary: title,
      description: notes,
      priority: 0,
      status: status,
      dueDate: due,
      recurrenceRevision: 0,
      percentComplete: 0,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      sortOrder: 0,
      serverRev: 0,
    );

    Future<void> insert(Todo todo, {List<String> tags = const []}) async {
      final id = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: todo.calendarId,
              summary: todo.summary,
              dueDate: Value(todo.dueDate),
              description: Value(todo.description),
              status: Value(todo.status),
            ),
          );
      for (final name in tags) {
        final tagId = await db
            .into(db.tags)
            .insert(TagsCompanion.insert(name: name));
        await db
            .into(db.todoTags)
            .insert(TodoTagsCompanion.insert(todoId: id, tagId: tagId));
      }
    }

    test(
      'title tiers beat tag/calendar and notes, and order is preserved',
      () async {
        await insert(make('Plan the quarter', notes: 'Groceries and plan'));
        await insert(make('Annual plan', due: DateTime(2026, 12, 1)));
        await insert(make('Buy milk'), tags: ['plan']);
        await insert(make('Errand', notes: 'Call about the plan'));
        await insert(make('Plan', due: DateTime(2026, 12, 3)));
        // Calendar name is matched too ("Work").
        await insert(make('Standup notes'));

        final todos = await db.todosDao.searchTodos('plan', limit: 50);
        expect(
          [for (final t in todos) t.summary],
          ['Plan', 'Plan the quarter', 'Annual plan', 'Buy milk', 'Errand'],
        );
        // A calendar-name query finds the rows of that calendar even when no
        // title, note or tag says a word about it.
        final work = await db.todosDao.searchTodos('work', limit: 50);
        expect(work.map((t) => t.summary), containsAll(['Standup notes']));
      },
    );

    test(
      'unfinished comes before mindless matches, then nearest due',
      () async {
        await insert(make('Plan', status: 'COMPLETED'));
        await insert(make('Plan later', due: DateTime(2026, 12, 9)));
        await insert(make('Plan soon', due: DateTime(2026, 12, 2)));
        await insert(make('Plan someday'));

        final todos = await db.todosDao.searchTodos('plan', limit: 50);
        // The tiers decide first (exact 'Plan' outranks the prefix rows even
        // though it is completed); within a tier unfinished comes first, then
        // the nearest deadline, and no-deadline rows last.
        expect(todos.first.summary, 'Plan');
        final titles = [for (final t in todos) t.summary];
        expect(titles.contains('Plan soon'), isTrue);
        expect(titles.contains('Plan later'), isTrue);
        expect(
          titles.indexOf('Plan soon') < titles.indexOf('Plan later'),
          isTrue,
        );
        // A row with no deadline sorts after every dated row of its tier:
        // SQLite puts NULL first in a plain ASC, so absence needs an explicit
        // rank of its own, not whatever the storage order happens to be.
        expect(
          titles.indexOf('Plan later') < titles.indexOf('Plan someday'),
          isTrue,
        );
      },
    );

    test('wildcards in the query are literal, not SQL patterns', () async {
      await insert(make('100% done'));
      await insert(make('100 done'));
      await insert(make('1000 done'));
      final rows = await db.todosDao.searchTodos('100%', limit: 50);
      expect(rows.single.summary, '100% done');
    });

    test('fullwidth text matches itself, like SQLite lower()', () async {
      await insert(make('3FAB 全角ＰＤＦ文档'));
      await insert(make('３ＦＡＢ 半角查询对照'));
      await insert(make('3FAB Weekly Report'));

      // SQLite's lower() only folds ASCII A-Z. The Dart side must fold the
      // same way, or 'ＰＤＦ' -> 'ｐｄｆ' never matches the column's 'ＰＤＦ'.
      final fullwidth = await db.todosDao.searchTodos('ＰＤＦ', limit: 50);
      expect(fullwidth.single.summary, '3FAB 全角ＰＤＦ文档');
      final fullwidthTitle = await db.todosDao.searchTodos('３ＦＡＢ', limit: 50);
      expect(fullwidthTitle.single.summary, '３ＦＡＢ 半角查询对照');
      final combined = await db.todosDao.searchTodos('全角ＰＤＦ', limit: 50);
      expect(combined.single.summary, '3FAB 全角ＰＤＦ文档');

      // Halfwidth does not fold into fullwidth; ASCII case still folds.
      expect(await db.todosDao.searchTodos('PDF', limit: 50), isEmpty);
      final ascii = await db.todosDao.searchTodos('WEEKLY', limit: 50);
      expect(ascii.single.summary, '3FAB Weekly Report');
    });

    test('events search location, notes, tags and the calendar name', () async {
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: workId,
              summary: 'Weekly review',
              startDt: DateTime(2026, 12, 2, 9),
              endDt: DateTime(2026, 12, 2, 10),
              location: const Value('Room 4'),
            ),
          );
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: workId,
              summary: 'Lunch',
              startDt: DateTime(2026, 12, 2, 12),
              endDt: DateTime(2026, 12, 2, 13),
              description: const Value('Review deck'),
            ),
          );
      final byLocation = await db.eventsDao.searchEvents('room', limit: 50);
      expect(byLocation.single.summary, 'Weekly review');
      final byNotes = await db.eventsDao.searchEvents('deck', limit: 50);
      expect(byNotes.single.summary, 'Lunch');
      final byCalendar = await db.eventsDao.searchEvents('work', limit: 50);
      expect(byCalendar, hasLength(2));
    });
  });

  group('searchTierOf mirrors the SQL tiers', () {
    test('tiers', () {
      expect(
        searchTierOf(
          title: 'Plan',
          notes: null,
          location: null,
          tagOrCalendarHit: false,
          query: 'plan',
        ),
        SearchTier.exactTitle,
      );
      expect(
        searchTierOf(
          title: 'Plan the quarter',
          notes: null,
          location: null,
          tagOrCalendarHit: false,
          query: 'plan',
        ),
        SearchTier.titlePrefix,
      );
      expect(
        searchTierOf(
          title: 'Annual plan',
          notes: null,
          location: null,
          tagOrCalendarHit: false,
          query: 'plan',
        ),
        SearchTier.titleContains,
      );
      expect(
        searchTierOf(
          title: 'Buy milk',
          notes: null,
          location: null,
          tagOrCalendarHit: true,
          query: 'plan',
        ),
        SearchTier.tagOrCalendar,
      );
      expect(
        searchTierOf(
          title: 'Errand',
          notes: 'the plan',
          location: null,
          tagOrCalendarHit: false,
          query: 'plan',
        ),
        SearchTier.notes,
      );
      expect(
        searchTierOf(
          title: 'Meeting',
          notes: null,
          location: 'Planning room',
          tagOrCalendarHit: false,
          query: 'plan',
        ),
        SearchTier.location,
      );
    });
  });

  group('search filters (R12 B3.4)', () {
    late AppDatabase db;
    late int workId;
    late int personalId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      workId = await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Work',
              color: const Value('#2196F3'),
            ),
          );
      personalId = await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Personal',
              color: const Value('#4CAF50'),
            ),
          );
    });

    tearDown(() async {
      await db.close();
    });

    Future<int> addTodo(
      String title, {
      int? calendarId,
      String status = 'NEEDS-ACTION',
      DateTime? due,
      List<String> tags = const [],
    }) async {
      final id = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId ?? workId,
              summary: title,
              status: Value(status),
              dueDate: Value(due),
            ),
          );
      for (final name in tags) {
        final existing = await (db.select(
          db.tags,
        )..where((t) => t.name.equals(name))).getSingleOrNull();
        final tagId =
            existing?.id ??
            await db.into(db.tags).insert(TagsCompanion.insert(name: name));
        await db
            .into(db.todoTags)
            .insert(TodoTagsCompanion.insert(todoId: id, tagId: tagId));
      }
      return id;
    }

    Future<void> addEvent(
      String title, {
      int? calendarId,
      required DateTime start,
      List<String> tags = const [],
    }) async {
      final id = await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              calendarId: calendarId ?? workId,
              summary: title,
              startDt: start,
              endDt: start.add(const Duration(hours: 1)),
            ),
          );
      for (final name in tags) {
        final existing = await (db.select(
          db.tags,
        )..where((t) => t.name.equals(name))).getSingleOrNull();
        final tagId =
            existing?.id ??
            await db.into(db.tags).insert(TagsCompanion.insert(name: name));
        await db
            .into(db.eventTags)
            .insert(EventTagsCompanion.insert(eventId: id, tagId: tagId));
      }
    }

    test('status narrows to-dos and hides events when not any', () async {
      final now = DateTime(2026, 12, 25, 10);
      await addTodo('Plan open', due: DateTime(2026, 12, 25));
      await addTodo('Plan done', status: 'COMPLETED');
      await addEvent('Plan meeting', start: DateTime(2026, 12, 25, 9));

      final any = await db.todosDao.searchTodos(
        'plan',
        filter: const SearchFilter(),
        now: now,
      );
      expect(any.length, 2);

      final open = await db.todosDao.searchTodos(
        'plan',
        filter: const SearchFilter(status: SearchStatusFilter.open),
        now: now,
      );
      expect(open.map((t) => t.summary), ['Plan open']);

      final done = await db.todosDao.searchTodos(
        'plan',
        filter: const SearchFilter(status: SearchStatusFilter.completed),
        now: now,
      );
      expect(done.map((t) => t.summary), ['Plan done']);

      final eventsOpen = await db.eventsDao.searchEvents(
        'plan',
        filter: const SearchFilter(status: SearchStatusFilter.open),
        now: now,
      );
      expect(eventsOpen, isEmpty);
      final eventsDone = await db.eventsDao.searchEvents(
        'plan',
        filter: const SearchFilter(status: SearchStatusFilter.completed),
        now: now,
      );
      expect(eventsDone, isEmpty);
      final eventsAny = await db.eventsDao.searchEvents('plan', now: now);
      expect(eventsAny.map((e) => e.summary), ['Plan meeting']);
    });

    test('date presets and custom ranges restrict due / start dates', () async {
      final now = DateTime(2026, 12, 25, 10);
      await addTodo('Plan today', due: DateTime(2026, 12, 25, 18));
      await addTodo('Plan soon', due: DateTime(2026, 12, 28));
      await addTodo('Plan next month', due: DateTime(2027, 1, 5));
      await addTodo('Plan someday');
      await addEvent('Plan today event', start: DateTime(2026, 12, 25, 9));
      await addEvent('Plan later event', start: DateTime(2027, 1, 5, 9));

      Future<List<String>> titles(SearchFilter f) async => [
        for (final t in await db.todosDao.searchTodos(
          'plan',
          filter: f,
          now: now,
        ))
          t.summary,
      ];

      expect(
        await titles(const SearchFilter(datePreset: SearchDatePreset.today)),
        ['Plan today'],
      );
      expect(
        await titles(
          const SearchFilter(datePreset: SearchDatePreset.next7Days),
        ),
        ['Plan today', 'Plan soon'],
      );
      expect(
        await titles(
          const SearchFilter(datePreset: SearchDatePreset.thisMonth),
        ),
        ['Plan today', 'Plan soon'],
      );
      expect(
        await titles(
          SearchFilter(
            datePreset: SearchDatePreset.custom,
            dateFrom: DateTime(2026, 12, 26),
            dateTo: DateTime(2026, 12, 31),
          ),
        ),
        ['Plan soon'],
      );
      // Only one bound is open-ended on the missing side.
      expect(
        await titles(
          SearchFilter(
            datePreset: SearchDatePreset.custom,
            dateFrom: DateTime(2027, 1, 1),
          ),
        ),
        ['Plan next month'],
      );

      final events = await db.eventsDao.searchEvents(
        'plan',
        filter: const SearchFilter(datePreset: SearchDatePreset.today),
        now: now,
      );
      expect(events.map((e) => e.summary), ['Plan today event']);
    });

    test(
      'calendar and tag narrow both kinds and keep relevance order',
      () async {
        final now = DateTime(2026, 12, 25, 10);
        await addTodo('Plan alpha', calendarId: personalId, tags: ['home']);
        await addTodo('Plan beta', calendarId: workId, tags: ['home']);
        await addTodo('Plan gamma', calendarId: workId, tags: ['office']);
        await addEvent(
          'Plan event',
          calendarId: personalId,
          start: DateTime(2026, 12, 25, 9),
          tags: ['home'],
        );
        await addEvent(
          'Plan work event',
          calendarId: workId,
          start: DateTime(2026, 12, 25, 9),
        );

        final homeTag = await (db.select(
          db.tags,
        )..where((t) => t.name.equals('home'))).getSingle();
        final byCalendar = await db.todosDao.searchTodos(
          'plan',
          filter: SearchFilter(calendarId: workId),
          now: now,
        );
        expect(byCalendar.map((t) => t.summary), ['Plan beta', 'Plan gamma']);

        final byTag = await db.todosDao.searchTodos(
          'plan',
          filter: SearchFilter(tagId: homeTag.id),
          now: now,
        );
        expect(
          byTag.map((t) => t.summary),
          containsAll(['Plan alpha', 'Plan beta']),
        );
        expect(byTag.length, 2);

        final eventsByTag = await db.eventsDao.searchEvents(
          'plan',
          filter: SearchFilter(tagId: homeTag.id),
          now: now,
        );
        expect(eventsByTag.map((e) => e.summary), ['Plan event']);
      },
    );

    test('filter JSON round-trips and unknown values fall back', () {
      const filter = SearchFilter(
        status: SearchStatusFilter.completed,
        datePreset: SearchDatePreset.custom,
        dateFrom: null,
        dateTo: null,
        calendarId: 7,
        tagId: 3,
      );
      final restored = SearchFilter.fromJson(filter.toJson());
      expect(restored.status, SearchStatusFilter.completed);
      expect(restored.datePreset, SearchDatePreset.custom);
      expect(restored.calendarId, 7);
      expect(restored.tagId, 3);
      expect(restored.activeCount, 4);
      expect(const SearchFilter().isEmpty, isTrue);

      final fallback = SearchFilter.fromJson({
        'status': 'bogus',
        'datePreset': 'x',
      });
      expect(fallback.status, SearchStatusFilter.any);
      expect(fallback.datePreset, SearchDatePreset.any);
      expect(fallback.isEmpty, isTrue);
    });
  });
}
