import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show TableUpdate, TableUpdateQuery;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/services/search_filter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SearchResults {
  final List<Event> events;
  final List<Todo> todos;
  final bool hasMoreEvents;
  final bool hasMoreTodos;

  /// The query this answer belongs to. The page uses it for the scroll key so
  /// returning from Detail keeps its offset while a new query starts at the
  /// top (§14.5).
  final String query;

  /// True while the next page is being appended.
  final bool loadingMore;

  SearchResults(
    this.events,
    this.todos, {
    this.hasMoreEvents = false,
    this.hasMoreTodos = false,
    this.query = '',
    this.loadingMore = false,
  });

  bool get isEmpty => events.isEmpty && todos.isEmpty;
  bool get hasMore => hasMoreEvents || hasMoreTodos;

  SearchResults copyWith({
    List<Event>? events,
    List<Todo>? todos,
    bool? hasMoreEvents,
    bool? hasMoreTodos,
    String? query,
    bool? loadingMore,
  }) => SearchResults(
    events ?? this.events,
    todos ?? this.todos,
    hasMoreEvents: hasMoreEvents ?? this.hasMoreEvents,
    hasMoreTodos: hasMoreTodos ?? this.hasMoreTodos,
    query: query ?? this.query,
    loadingMore: loadingMore ?? this.loadingMore,
  );
}

const int kSearchPageSize = 50;

/// SharedPreferences key holding the persisted [SearchFilter] JSON.
const kSearchFilterPrefKey = 'r9_search_filter';

/// The active Search narrowing (status / date range / calendar / tag).
///
/// Persisted so reopening Search keeps the user's filter; a fresh install has
/// an empty filter. Changing it resets paging because the session key changes.
class SearchFilterNotifier extends Notifier<SearchFilter> {
  @override
  SearchFilter build() {
    Future.microtask(_restore);
    return const SearchFilter();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(kSearchFilterPrefKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        state = SearchFilter.fromJson(decoded);
      }
    } catch (_) {
      // A corrupt preference falls back to the empty filter.
    }
  }

  Future<void> set(SearchFilter filter) async {
    if (state == filter) return;
    state = filter;
    final prefs = await SharedPreferences.getInstance();
    if (filter.isEmpty) {
      await prefs.remove(kSearchFilterPrefKey);
    } else {
      await prefs.setString(kSearchFilterPrefKey, jsonEncode(filter.toJson()));
    }
  }

  Future<void> clear() => set(const SearchFilter());
}

final searchFilterProvider =
    NotifierProvider<SearchFilterNotifier, SearchFilter>(
      SearchFilterNotifier.new,
    );

/// One query + filter pair; the session family key so a filter change starts
/// a fresh first page instead of appending to the old result set.
typedef SearchKey = ({String query, SearchFilter filter});

final searchResultsProvider = FutureProvider.autoDispose
    .family<SearchResults, SearchKey>((ref, key) async {
      final query = key.query;
      final filter = key.filter;
      if (query.trim().isEmpty) return SearchResults([], []);
      var disposed = false;
      ref.onDispose(() => disposed = true);
      // Direct execution without double debouncing: SearchPage already debounces user input.
      if (disposed) return SearchResults([], []);
      if (ref.state.hasError && ref.state.error != null) {
        return SearchResults([], []);
      }
      final db = ref.read(databaseProvider);
      final events = await db.eventsDao.searchEvents(
        query.trim(),
        limit: kSearchPageSize + 1,
        filter: filter,
      );
      final todos = await db.todosDao.searchTodos(
        query.trim(),
        limit: kSearchPageSize + 1,
        filter: filter,
      );
      final hasMoreEvents = events.length > kSearchPageSize;
      final hasMoreTodos = todos.length > kSearchPageSize;
      return SearchResults(
        hasMoreEvents ? events.sublist(0, kSearchPageSize) : events,
        hasMoreTodos ? todos.sublist(0, kSearchPageSize) : todos,
        hasMoreEvents: hasMoreEvents,
        hasMoreTodos: hasMoreTodos,
        query: query.trim(),
      );
    });

/// Holds the search session key that must remain alive while a detail or
/// draft opened from Search sits in front of it. Cleared once Search remounts
/// or the user leaves the return flow.
final searchKeepAliveProvider = StateProvider<SearchKey?>((ref) => null);

/// One query's live result set.
///
/// §14.4: "load more" appends a page, so it asks the database for the offset
/// it does not already have instead of re-reading pages 1..N. The first page
/// still comes from [searchResultsProvider], which is what tests and any
/// caller-level override already speak.
///
/// §14.5: live `db.tableUpdates` refreshes already-loaded rows in one query per
/// kind, so an edit made in Detail (or any background sync) is visible without
/// collapsing the list back to the first page or losing the scroll position.
class SearchSession extends StateNotifier<AsyncValue<SearchResults>> {
  SearchSession(this._ref, this.query, this.filter)
    : super(const AsyncValue.loading()) {
    _loadFirstPage();
    _watchTableUpdates();
  }

  final Ref _ref;
  final String query;
  final SearchFilter filter;
  StreamSubscription<Set<TableUpdate>>? _updatesSub;
  bool _refreshing = false;
  bool _refreshQueued = false;

  SearchKey get _key => (query: query, filter: filter);

  void _watchTableUpdates() {
    if (query.trim().isEmpty) return;
    final db = _ref.read(databaseProvider);
    _updatesSub = db
        .tableUpdates(TableUpdateQuery.onAllTables([db.todos, db.events]))
        .listen((_) {
          if (!mounted) return;
          // Wait until the first page has settled so overridden
          // `searchResultsProvider` futures are never raced by a DB query.
          if (state.valueOrNull == null) return;
          unawaited(refresh());
        });
  }

  @override
  void dispose() {
    _updatesSub?.cancel();
    _updatesSub = null;
    super.dispose();
  }

  Future<void> _loadFirstPage() async {
    try {
      final results = await _ref.read(searchResultsProvider(_key).future);
      if (!mounted) return;
      state = AsyncValue.data(results);
    } catch (error, stack) {
      if (!mounted) return;
      state = AsyncValue.error(error, stack);
    }
  }

  /// Refreshes all currently loaded rows without collapsing loaded pages back
  /// to the first page.
  Future<void> refresh() async {
    if (!mounted || query.trim().isEmpty) return;
    if (_refreshing) {
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    try {
      do {
        _refreshQueued = false;
        final current = state.valueOrNull;
        if (current == null) {
          await _loadFirstPage();
          continue;
        }
        final db = _ref.read(databaseProvider);
        final eventLimit = current.events.length > kSearchPageSize
            ? current.events.length
            : kSearchPageSize;
        final todoLimit = current.todos.length > kSearchPageSize
            ? current.todos.length
            : kSearchPageSize;
        final events = await db.eventsDao.searchEvents(
          query,
          limit: eventLimit + 1,
          filter: filter,
        );
        final todos = await db.todosDao.searchTodos(
          query,
          limit: todoLimit + 1,
          filter: filter,
        );
        if (!mounted) return;
        final hasMoreEvents = events.length > eventLimit;
        final hasMoreTodos = todos.length > todoLimit;
        state = AsyncValue.data(
          SearchResults(
            hasMoreEvents ? events.sublist(0, eventLimit) : events,
            hasMoreTodos ? todos.sublist(0, todoLimit) : todos,
            hasMoreEvents: hasMoreEvents,
            hasMoreTodos: hasMoreTodos,
            query: current.query,
          ),
        );
      } while (_refreshQueued && mounted);
    } catch (_) {
      // Keep the rows already shown if a background refresh fails.
    } finally {
      _refreshing = false;
    }
  }

  Future<void> loadMore() async {
    final current = state.valueOrNull;
    if (current == null || current.loadingMore || !current.hasMore) return;
    state = AsyncValue.data(current.copyWith(loadingMore: true));
    try {
      final db = _ref.read(databaseProvider);
      final events = current.hasMoreEvents
          ? await db.eventsDao.searchEvents(
              query,
              limit: kSearchPageSize + 1,
              offset: current.events.length,
              filter: filter,
            )
          : const <Event>[];
      final todos = current.hasMoreTodos
          ? await db.todosDao.searchTodos(
              query,
              limit: kSearchPageSize + 1,
              offset: current.todos.length,
              filter: filter,
            )
          : const <Todo>[];
      if (!mounted) return;
      final hasMoreEvents = events.length > kSearchPageSize;
      final hasMoreTodos = todos.length > kSearchPageSize;
      // Offset paging over a list that changed between pages can repeat a
      // row; identity keeps the appended page from showing it twice.
      final eventIds = {for (final event in current.events) event.id};
      final todoIds = {for (final todo in current.todos) todo.id};
      state = AsyncValue.data(
        SearchResults(
          [
            ...current.events,
            ...events
                .take(kSearchPageSize)
                .where((event) => eventIds.add(event.id)),
          ],
          [
            ...current.todos,
            ...todos
                .take(kSearchPageSize)
                .where((todo) => todoIds.add(todo.id)),
          ],
          hasMoreEvents: hasMoreEvents,
          hasMoreTodos: hasMoreTodos,
          query: current.query,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      // Keep the rows already read; only the append failed.
      state = AsyncValue.data(current.copyWith(loadingMore: false));
    }
  }
}

final searchSessionProvider = StateNotifierProvider.autoDispose
    .family<SearchSession, AsyncValue<SearchResults>, SearchKey>((ref, key) {
      KeepAliveLink? keepAlive;
      void syncKeepAlive() {
        final active = ref.read(searchKeepAliveProvider);
        final matches = active == key;
        if (matches && keepAlive == null) {
          keepAlive = ref.keepAlive();
        } else if (!matches && keepAlive != null) {
          keepAlive!.close();
          keepAlive = null;
        }
      }

      syncKeepAlive();
      ref.listen<SearchKey?>(
        searchKeepAliveProvider,
        (_, __) => syncKeepAlive(),
      );
      ref.onDispose(() {
        keepAlive?.close();
        keepAlive = null;
      });
      return SearchSession(ref, key.query.trim(), key.filter);
    });
