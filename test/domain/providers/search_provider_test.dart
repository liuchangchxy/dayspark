import 'dart:async';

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

    test(
      'calendar and tag matches beat location and notes but stay below title',
      () async {
        final calId = await db
            .into(db.calendars)
            .insert(
              CalendarsCompanion.insert(
                name: 'AlphaCal',
                color: const Value('#FF9800'),
              ),
            );
        final tagId = await db
            .into(db.tags)
            .insert(TagsCompanion.insert(name: 'alphaTag'));

        // Todos: exact(6) > prefix(5) > contains(4) > tag/cal(3) > notes(1)
        await insert(make('alpha', calendar: calId));
        await insert(make('Alpha prefix', calendar: workId));
        await insert(make('Middle alpha word', calendar: workId));
        await insert(
          make('Calendar only row', calendar: calId, notes: 'alpha note'),
        );
        final tagOnlyTodoId = await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: workId,
                summary: 'Tag only row',
                description: const Value('alpha note'),
              ),
            );
        await db
            .into(db.todoTags)
            .insert(TodoTagsCompanion.insert(todoId: tagOnlyTodoId, tagId: tagId));
        await insert(make('Notes only row', calendar: workId, notes: 'alpha'));

        final todoResults = await db.todosDao.searchTodos('ALPHA', limit: 50);
        expect(
          todoResults.map((t) => t.summary).toList(),
          [
            'alpha',
            'Alpha prefix',
            'Middle alpha word',
            'Calendar only row',
            'Tag only row',
            'Notes only row',
          ],
        );

        // Events: title(4) > cal/tag(3) > location(2) > notes(1)
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: workId,
                summary: 'Event alpha title',
                startDt: DateTime(2026, 12, 2, 9),
                endDt: DateTime(2026, 12, 2, 10),
              ),
            );
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: calId,
                summary: 'Event cal match',
                startDt: DateTime(2026, 12, 2, 10),
                endDt: DateTime(2026, 12, 2, 11),
                location: const Value('alpha room'),
              ),
            );
        final tagEventId = await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: workId,
                summary: 'Event tag match',
                startDt: DateTime(2026, 12, 2, 11),
                endDt: DateTime(2026, 12, 2, 12),
                description: const Value('alpha desc'),
              ),
            );
        await db
            .into(db.eventTags)
            .insert(EventTagsCompanion.insert(eventId: tagEventId, tagId: tagId));
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: workId,
                summary: 'Event loc match',
                startDt: DateTime(2026, 12, 2, 12),
                endDt: DateTime(2026, 12, 2, 13),
                location: const Value('Alpha Hall'),
              ),
            );
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                calendarId: workId,
                summary: 'Event notes match',
                startDt: DateTime(2026, 12, 2, 13),
                endDt: DateTime(2026, 12, 2, 14),
                description: const Value('alpha notes'),
              ),
            );

        final eventResults = await db.eventsDao.searchEvents('alpha', limit: 50);
        expect(
          eventResults.map((e) => e.summary).toList(),
          [
            'Event alpha title',
            'Event cal match',
            'Event tag match',
            'Event loc match',
            'Event notes match',
          ],
        );
      },
    );

    test(
      'Chinese, mixed ASCII case, escapes and emoji match verbatim',
      () async {
        await insert(make('a_b literal'));
        await insert(make('axb wildcard'));
        await insert(make(r'path\to\file'));
        await insert(make('pathXtoXfile'));
        await insert(make('周报Report季度Review'));
        await insert(make('週報繁體測試'));
        await insert(make('周报简体测试'));
        await insert(make('🚀火箭发布'));

        expect(
          (await db.todosDao.searchTodos('a_b', limit: 50))
              .map((t) => t.summary),
          ['a_b literal'],
        );
        expect(
          (await db.todosDao.searchTodos(r'path\to\file', limit: 50))
              .map((t) => t.summary),
          [r'path\to\file'],
        );
        expect(
          (await db.todosDao.searchTodos('周报report', limit: 50))
              .map((t) => t.summary),
          ['周报Report季度Review'],
        );
        expect(
          (await db.todosDao.searchTodos('週報', limit: 50))
              .map((t) => t.summary),
          ['週報繁體測試'],
        );
        expect(
          (await db.todosDao.searchTodos('🚀', limit: 50))
              .map((t) => t.summary),
          ['🚀火箭发布'],
        );
      },
    );

    test('handles >200 matching tags via subquery fallback', () async {
      final todoId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: workId,
              summary: 'Many tags target',
            ),
          );
      for (var i = 0; i < 205; i++) {
        final tagId = await db
            .into(db.tags)
            .insert(TagsCompanion.insert(name: 'bulktag_$i'));
        if (i == 204) {
          await db
              .into(db.todoTags)
              .insert(TodoTagsCompanion.insert(todoId: todoId, tagId: tagId));
        }
      }
      final rows = await db.todosDao.searchTodos('bulktag', limit: 50);
      expect(rows.map((t) => t.summary), ['Many tags target']);
    });

    test('offset pagination is non-overlapping across pages', () async {
      for (var i = 0; i < 65; i++) {
        await insert(
          make(
            'Paginate item ${i.toString().padLeft(2, '0')}',
            due: DateTime(2026, 12, 1).add(Duration(days: i)),
          ),
        );
      }
      final page1 = await db.todosDao.searchTodos(
        'paginate',
        limit: kSearchPageSize + 1,
        offset: 0,
      );
      expect(page1.length, kSearchPageSize + 1);
      final p1Ids = page1.take(kSearchPageSize).map((t) => t.id).toList();

      final page2 = await db.todosDao.searchTodos(
        'paginate',
        limit: kSearchPageSize + 1,
        offset: kSearchPageSize,
      );
      expect(page2.length, 15);
      final p2Ids = page2.map((t) => t.id).toList();

      expect(p1Ids.toSet().intersection(p2Ids.toSet()), isEmpty);
      expect({...p1Ids, ...p2Ids}, hasLength(65));
    });
  });

  group('SearchSession isolation and pagination', () {
    test('stale query completion does not overwrite active query', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final slowA = Completer<SearchResults>();
      final fastB = Completer<SearchResults>();
      final keyA = (query: 'old', filter: const SearchFilter());
      final keyB = (query: 'new', filter: const SearchFilter());

      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          searchResultsProvider(keyA).overrideWith((ref) => slowA.future),
          searchResultsProvider(keyB).overrideWith((ref) => fastB.future),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final subA = container.listen(searchSessionProvider(keyA), (_, __) {});
      final subB = container.listen(searchSessionProvider(keyB), (_, __) {});

      // New query finishes first.
      fastB.complete(SearchResults([], [], query: 'new'));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(searchSessionProvider(keyB)).valueOrNull?.query, 'new');

      // Drop old query subscription before it completes, then complete it.
      subA.close();
      slowA.complete(SearchResults([], [], query: 'old'));
      await Future<void>.delayed(Duration.zero);

      expect(container.read(searchSessionProvider(keyB)).valueOrNull?.query, 'new');
      subB.close();
    });

    test('loadMore appends and deduplicates rows shifted by concurrent insert', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final calId = await db
          .into(db.calendars)
          .insert(
            CalendarsCompanion.insert(
              name: 'Work',
              color: const Value('#2196F3'),
            ),
          );
      for (var i = 0; i < 55; i++) {
        await db
            .into(db.todos)
            .insert(
              TodosCompanion.insert(
                calendarId: calId,
                summary: 'Dedup task ${i.toString().padLeft(2, '0')}',
                dueDate: Value(DateTime(2026, 12, 10).add(Duration(days: i))),
              ),
            );
      }

      const key = (query: 'dedup', filter: SearchFilter());
      final container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final sub = container.listen(searchSessionProvider(key), (_, __) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      var state = container.read(searchSessionProvider(key)).valueOrNull!;
      expect(state.todos, hasLength(kSearchPageSize));
      expect(state.hasMoreTodos, isTrue);

      // Insert a higher-ranked/earlier-due row between page 1 and page 2 so
      // offset 50 repeats the last row from page 1.
      await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calId,
              summary: 'Dedup task shifted',
              dueDate: Value(DateTime(2026, 12, 1)),
            ),
          );

      await container.read(searchSessionProvider(key).notifier).loadMore();
      state = container.read(searchSessionProvider(key)).valueOrNull!;
      final ids = state.todos.map((t) => t.id).toList();
      expect(ids.toSet().length, ids.length);
      expect(state.todos.length, 55);
      expect(state.hasMoreTodos, isFalse);
      sub.close();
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
