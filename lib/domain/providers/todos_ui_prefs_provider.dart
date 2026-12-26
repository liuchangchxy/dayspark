import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/local/database/app_database.dart';
import '../records/todo_occurrence.dart';
import '../utils/effort.dart';

const sixThingsModePrefKey = 'six_things_mode';
const _hideCompletedKey = 'hide_completed';
const _showCalendarNameKey = 'todo_show_calendar';
const _showDueKey = 'todo_show_due';
const todoSeriesCapPrefKey = 'todo_series_cap';
const todoOverdueLookbackPrefKey = 'todo_overdue_lookback_days';
const todoUpcomingDaysPrefKey = 'todo_upcoming_days';
const _sortModeKey = 'todo_sort_mode';

/// Per-series display cap choices (R9.1 §13.5.4). 0 means "all".
const kSeriesCapChoices = <int>[0, 1, 2, 3];
const kDefaultSeriesCap = 2;

/// Overdue lookback choices in civil days (R9.1 §43).
const kOverdueLookbackChoices = <int>[7, 30, 90];

/// Future preview choices in civil days for the occurrence picker (R9.1 §43).
const kUpcomingDaysChoices = <int>[7, 30, 90, 365];

/// Accepts only a known choice; anything else (including null) falls back to
/// the default so an old or hand-edited preference never breaks a list.
int normalizeSeriesCap(int? stored) =>
    stored != null && kSeriesCapChoices.contains(stored)
    ? stored
    : kDefaultSeriesCap;

int normalizeOverdueLookbackDays(int? stored) =>
    stored != null && kOverdueLookbackChoices.contains(stored)
    ? stored
    : kDefaultOverdueLookbackDays;

int normalizeUpcomingDays(int? stored) =>
    stored != null && kUpcomingDaysChoices.contains(stored)
    ? stored
    : kDefaultUpcomingDays;

/// How the to-do lists order items (R9.1 §13.8). The default keeps every
/// surface's existing order (deadline, then priority); the other two order
/// by estimated effort and always keep unestimated items last.
enum TodoSortMode {
  defaultOrder,
  effortAsc,
  effortDesc,
  createdNewest,
  custom,
}

class TodoSortModeNotifier extends Notifier<TodoSortMode> {
  @override
  TodoSortMode build() {
    Future.microtask(_load);
    return TodoSortMode.defaultOrder;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_sortModeKey);
      if (stored == null) return;
      for (final mode in TodoSortMode.values) {
        if (mode.name == stored) {
          state = mode;
          return;
        }
      }
    } catch (error) {
      debugPrint('todo sort mode preference: $error');
    }
  }

  Future<void> set(TodoSortMode value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_sortModeKey, value.name);
    } catch (error) {
      debugPrint('todo sort mode preference: $error');
    }
  }
}

final todoSortModeProvider = NotifierProvider<TodoSortModeNotifier, TodoSortMode>(
  TodoSortModeNotifier.new,
);

/// Returns [items] ordered by [mode]. Unestimated to-dos (null or 0) always
/// sort last in both effort modes; ties keep their incoming order so the
/// existing deadline/priority order resolves equal effort deterministically.
List<T> applyTodoSortMode<T>(
  List<T> items,
  TodoSortMode mode,
  Todo Function(T) todoOf,
) {
  if (mode == TodoSortMode.defaultOrder || items.length < 2) return items;
  final indexed = [
    for (var i = 0; i < items.length; i++) (item: items[i], index: i),
  ];
  indexed.sort((a, b) {
    final ta = todoOf(a.item);
    final tb = todoOf(b.item);
    int? primary;
    switch (mode) {
      case TodoSortMode.defaultOrder:
        break;
      case TodoSortMode.effortAsc:
      case TodoSortMode.effortDesc:
        final ae = normalizeEffortMinutes(ta.effortMinutes);
        final be = normalizeEffortMinutes(tb.effortMinutes);
        if (ae == null && be == null) break;
        if (ae == null) return 1;
        if (be == null) return -1;
        primary = mode == TodoSortMode.effortAsc
            ? ae.compareTo(be)
            : be.compareTo(ae);
      case TodoSortMode.createdNewest:
        primary = tb.createdAt.compareTo(ta.createdAt);
      case TodoSortMode.custom:
        primary = ta.sortOrder.compareTo(tb.sortOrder);
    }
    if (primary != null && primary != 0) return primary;
    return a.index.compareTo(b.index);
  });
  return [for (final entry in indexed) entry.item];
}

/// A persisted integer choice validated against a fixed choice set (R9.1
/// §43). The stored value is normalized on read and on write, so legacy
/// defaults, out-of-range values and non-choice values all settle on a
/// supported choice.
class TodoWindowPrefNotifier extends Notifier<int> {
  TodoWindowPrefNotifier(
    this._key,
    this._default,
    this._normalize,
  );

  final String _key;
  final int _default;
  final int Function(int?) _normalize;

  @override
  int build() {
    Future.microtask(_load);
    return _default;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = _normalize(prefs.getInt(_key));
    } catch (error) {
      debugPrint('todo window preference $_key: $error');
    }
  }

  Future<void> set(int value) async {
    final normalized = _normalize(value);
    state = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_key, normalized);
    } catch (error) {
      debugPrint('todo window preference $_key: $error');
    }
  }
}

/// How many missed occurrences of one series a list shows before folding the
/// rest into "还有 N 条" (R9.1 §13.5.4). 0 means no cap. Display only — the
/// projection keeps every occurrence.
final todoSeriesCapProvider = NotifierProvider<TodoWindowPrefNotifier, int>(
  () => TodoWindowPrefNotifier(
    todoSeriesCapPrefKey,
    kDefaultSeriesCap,
    normalizeSeriesCap,
  ),
);

/// How many civil days back overdue and missed occurrences are shown (R9.1
/// §43). Defaults to 30 and accepts 7 / 30 / 90.
final todoOverdueLookbackProvider =
    NotifierProvider<TodoWindowPrefNotifier, int>(
      () => TodoWindowPrefNotifier(
        todoOverdueLookbackPrefKey,
        kDefaultOverdueLookbackDays,
        normalizeOverdueLookbackDays,
      ),
    );

/// How many civil days ahead the occurrence picker expands a series (R9.1
/// §43). Defaults to 90 and accepts 7 / 30 / 90 / 365.
final todoUpcomingDaysProvider = NotifierProvider<TodoWindowPrefNotifier, int>(
  () => TodoWindowPrefNotifier(
    todoUpcomingDaysPrefKey,
    kDefaultUpcomingDays,
    normalizeUpcomingDays,
  ),
);

/// Six Things is a toggle the user flips and expects to see immediately.
///
/// It used to be a FutureProvider that the setter invalidated, so every tap
/// went back to `loading` and the list flashed to the full length before
/// collapsing again. The preference is now held in state: the tap updates it
/// first, persistence follows.
class SixThingsModeNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(_load);
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getBool(sixThingsModePrefKey);
      if (stored != null) state = stored;
    } catch (error) {
      debugPrint('six things preference: $error');
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(sixThingsModePrefKey, enabled);
    } catch (error) {
      debugPrint('six things preference: $error');
    }
  }
}

final sixThingsModeProvider = NotifierProvider<SixThingsModeNotifier, bool>(
  SixThingsModeNotifier.new,
);

final hideCompletedProvider = FutureProvider<bool>((ref) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getBool(_hideCompletedKey) ?? false;
});

final setHideCompletedProvider = Provider<Future<void> Function(bool)>((ref) {
  return (bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_hideCompletedKey, enabled);
    ref.invalidate(hideCompletedProvider);
  };
});

/// Settings · 待办 has two list-detail switches: whether a row prints its
/// calendar name and whether it prints its deadline. Both default on — the
/// prototype's `todoPref.meta` / `todoPref.due` — and both are display-only.
class TodoListDetailNotifier extends Notifier<bool> {
  TodoListDetailNotifier(this._key, this._default);

  final String _key;
  final bool _default;

  @override
  bool build() {
    Future.microtask(_load);
    return _default;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getBool(_key);
      if (stored != null) state = stored;
    } catch (error) {
      debugPrint('todo list detail preference: $error');
    }
  }

  Future<void> set(bool value) async {
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, value);
    } catch (error) {
      debugPrint('todo list detail preference: $error');
    }
  }
}

/// Whether the to-do list prints each row's calendar name.
final todoShowCalendarProvider =
    NotifierProvider<TodoListDetailNotifier, bool>(
      () => TodoListDetailNotifier(_showCalendarNameKey, true),
    );

/// Whether the to-do list prints each row's deadline.
final todoShowDueProvider = NotifierProvider<TodoListDetailNotifier, bool>(
  () => TodoListDetailNotifier(_showDueKey, true),
);

const _rolloverPromptDateKey = 'todo_rollover_prompt_date';

/// Civil date (yyyy-MM-dd) on which the "move unfinished to today" prompt was
/// last handled (dismissed or applied). Null while the stored value loads, so
/// the banner never flashes before a same-day dismissal is read back.
class TodoRolloverPromptNotifier extends Notifier<String?> {
  @override
  String? build() {
    Future.microtask(_load);
    return null;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      state = prefs.getString(_rolloverPromptDateKey) ?? '';
    } catch (error) {
      debugPrint('rollover prompt preference: $error');
      state = '';
    }
  }

  Future<void> markHandled(DateTime day) async {
    final key = rolloverPromptDateKey(day);
    state = key;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_rolloverPromptDateKey, key);
    } catch (error) {
      debugPrint('rollover prompt preference: $error');
    }
  }
}

String rolloverPromptDateKey(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Last date the rollover prompt was dismissed or applied. The Today page
/// shows the prompt only when it has loaded and is not today's key.
final todoRolloverPromptProvider =
    NotifierProvider<TodoRolloverPromptNotifier, String?>(
      TodoRolloverPromptNotifier.new,
    );
