import 'dart:async';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter/foundation.dart' show debugPrint, listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/navigation/r9_view.dart';
import '../../domain/navigation/start_view.dart';
import 'format.dart';
import 'tokens.dart';

export '../../domain/navigation/r9_view.dart';

enum R9TodoMode { unscheduled, all, due }

enum R9Overlay {
  none,
  settings,
  account,
  search,
  ai,
  stats,
  systemCalendar,
  recurring,
}

class R9Workspace {
  const R9Workspace({
    this.view = R9View.today,
    this.viewStack = const [],
    this.dockOrder = defaultDockOrder,
    this.startView = R9View.today,
    required this.browseDate,
    this.todoMode = R9TodoMode.all,
    this.includeSubtasks = true,
    this.overlay = R9Overlay.none,
    this.todoDetailId,
    this.todoOccurrence,
    this.eventDetailId,
    this.eventOccurrenceStart,
    this.lastEventOccurrence = const {},
    this.calendarFilterId,
    this.tagFilterId,
    this.spaceFilter,
    this.autonomyFilter,
    this.settingsSection,
    this.planOpen = true,
    this.expandedGroups = const {},
    this.railStart,
    this.detailPaneWidth = defaultDetailPaneWidth,
  });

  static const double defaultDetailPaneWidth = 400;

  final R9View view;

  /// Origins of in-page jumps (Today → Todo unscheduled, Today → Calendar,
  /// Todo → Calendar …). Direct tab clicks clear it; system back pops it
  /// before leaving the app.
  final List<R9View> viewStack;

  /// Mobile bottom-navigation order, persisted after a long-press drag.
  final List<R9View> dockOrder;
  static const List<R9View> defaultDockOrder = [
    R9View.today,
    R9View.todo,
    R9View.calendar,
    R9View.me,
  ];

  /// The page the app opens on. Stored under `default_tab` (the same key the
  /// retired three-tab `AppTab` model used) so an existing choice survives.
  /// Every workspace view can be chosen, including Me.
  final R9View startView;
  final DateTime browseDate;
  final R9TodoMode todoMode;

  /// Whether the Todo "All" view flattens subtasks at every level into the
  /// list (true by default) or shows only top-level to-dos.
  final bool includeSubtasks;
  final R9Overlay overlay;
  final int? todoDetailId;
  final String? todoOccurrence;
  final int? eventDetailId;
  final DateTime? eventOccurrenceStart;

  /// `detail.js S.lastOcc`: the instance each event was last viewed at, so
  /// 回到本次 returns to the same date rather than today's occurrence.
  final Map<int, DateTime> lastEventOccurrence;
  final int? calendarFilterId;
  final int? tagFilterId;

  /// Space slug the to-do list is narrowed to (null = all spaces). It lives
  /// here rather than in the page's State so opening a detail or switching
  /// tabs never silently resets the user's filter.
  final String? spaceFilter;

  /// AI autonomy judgement the to-do list is narrowed to (R9.1 §53):
  /// `autonomous`, `human_required` or null (any). Together with the calendar,
  /// tag and space filters it narrows the current view only.
  final String? autonomyFilter;

  /// Which settings section the overlay opens on. External entries (Me → About)
  /// set this; the settings page itself keeps its own live section after that.
  final String? settingsSection;

  /// Whether the Calendar's 待安排 planning rail is showing. The prototype
  /// defaults it open and remembers the toggle per session.
  final bool planOpen;

  /// Per-group open state, exactly like the prototype's `S.exp` map: a key
  /// present here overrides the group's default, an absent key follows it.
  /// A Set of "collapsed" keys could not express a default-closed group being
  /// opened, which is how Done and Today's due group start.
  final Map<String, bool> expandedGroups;

  /// The first day of the Todo week strip. The prototype remembers it and only
  /// reshuffles when the browse date leaves the window (`core.js` railStart).
  final DateTime? railStart;

  /// Width of the desktop right-hand detail pane (>=1180px master-detail).
  /// Persisted as `r9_detail_pane_width`; clamped per window at render time.
  final double detailPaneWidth;

  bool get hasDetail => todoDetailId != null || eventDetailId != null;

  bool get hasViewHistory => viewStack.isNotEmpty;

  bool groupOpen(String key, {bool fallback = true}) =>
      expandedGroups[key] ?? fallback;

  R9Workspace copyWith({
    R9View? view,
    List<R9View>? viewStack,
    List<R9View>? dockOrder,
    R9View? startView,
    DateTime? browseDate,
    R9TodoMode? todoMode,
    bool? includeSubtasks,
    R9Overlay? overlay,
    Object? todoDetailId = _unset,
    Object? todoOccurrence = _unset,
    Object? eventDetailId = _unset,
    Object? eventOccurrenceStart = _unset,
    Map<int, DateTime>? lastEventOccurrence,
    Object? calendarFilterId = _unset,
    Object? tagFilterId = _unset,
    Object? spaceFilter = _unset,
    Object? autonomyFilter = _unset,
    Object? settingsSection = _unset,
    bool? planOpen,
    Map<String, bool>? expandedGroups,
    Object? railStart = _unset,
    double? detailPaneWidth,
  }) {
    return R9Workspace(
      view: view ?? this.view,
      viewStack: viewStack ?? this.viewStack,
      dockOrder: dockOrder ?? this.dockOrder,
      startView: startView ?? this.startView,
      browseDate: browseDate ?? this.browseDate,
      todoMode: todoMode ?? this.todoMode,
      includeSubtasks: includeSubtasks ?? this.includeSubtasks,
      overlay: overlay ?? this.overlay,
      todoDetailId: identical(todoDetailId, _unset)
          ? this.todoDetailId
          : todoDetailId as int?,
      todoOccurrence: identical(todoOccurrence, _unset)
          ? this.todoOccurrence
          : todoOccurrence as String?,
      eventDetailId: identical(eventDetailId, _unset)
          ? this.eventDetailId
          : eventDetailId as int?,
      eventOccurrenceStart: identical(eventOccurrenceStart, _unset)
          ? this.eventOccurrenceStart
          : eventOccurrenceStart as DateTime?,
      lastEventOccurrence: lastEventOccurrence ?? this.lastEventOccurrence,
      calendarFilterId: identical(calendarFilterId, _unset)
          ? this.calendarFilterId
          : calendarFilterId as int?,
      tagFilterId: identical(tagFilterId, _unset)
          ? this.tagFilterId
          : tagFilterId as int?,
      spaceFilter: identical(spaceFilter, _unset)
          ? this.spaceFilter
          : spaceFilter as String?,
      autonomyFilter: identical(autonomyFilter, _unset)
          ? this.autonomyFilter
          : autonomyFilter as String?,
      settingsSection: identical(settingsSection, _unset)
          ? this.settingsSection
          : settingsSection as String?,
      planOpen: planOpen ?? this.planOpen,
      expandedGroups: expandedGroups ?? this.expandedGroups,
      railStart: identical(railStart, _unset)
          ? this.railStart
          : railStart as DateTime?,
      detailPaneWidth: detailPaneWidth ?? this.detailPaneWidth,
    );
  }
}

const Object _unset = Object();

class R9WorkspaceNotifier extends Notifier<R9Workspace> {
  // View preferences the prototype persists across launches (`DS.persist()`):
  // the browse date, its week strip, the to-do mode, the active filters and the
  // planning rail's open state.
  static const _prefsBrowse = 'r9_workspace_browse';
  static const _prefsRail = 'r9_workspace_rail';
  static const _prefsMode = 'r9_workspace_todo_mode';
  static const _prefsIncludeSubtasks = 'r9_workspace_include_subtasks';
  static const _prefsCalendar = 'r9_workspace_calendar_filter';
  static const _prefsTag = 'r9_workspace_tag_filter';
  static const _prefsSpace = 'r9_workspace_space_filter';
  static const _prefsAutonomy = 'r9_workspace_autonomy_filter';
  static const _prefsPlanOpen = 'r9_workspace_plan_open';
  static const _prefsDockOrder = 'r9_workspace_dock_order';
  static const _prefsDetailPaneWidth = 'r9_detail_pane_width';
  bool _disposed = false;
  DateTime? _lastToday;
  bool _browsedThisSession = false;
  bool _restored = false;

  @override
  R9Workspace build() {
    ref.onDispose(() => _disposed = true);
    // Keep this listener alive for the notifier's lifetime; the clock update
    // itself does not change workspace state, only the rollover reaction does.
    ref.listen<DateTime>(r9ClockProvider, (_, now) => _onClockChanged(now));
    final today = r9Day(ref.read(r9ClockProvider));
    _lastToday = today;
    _browsedThisSession = false;
    _restored = false;
    final initial = R9Workspace(browseDate: today);
    Future.microtask(_restore);
    return initial;
  }

  /// Advances the remembered browse date when a real day boundary passes and
  /// the user was still on the previous "today". An explicitly browsed date
  /// (or one restored from a different day) stays untouched.
  void _onClockChanged(DateTime now) {
    final today = r9Day(now);
    final previous = _lastToday;
    _lastToday = today;
    if (previous == null || !today.isAfter(previous) || !_restored) return;
    if (!r9SameDay(state.browseDate, previous) && _browsedThisSession) return;
    final current = state;
    if (!r9SameDay(current.browseDate, previous)) return;
    final rail = current.railStart;
    final nextRail = rail != null && r9SameDay(rail, r9AddDays(previous, -1))
        ? r9AddDays(today, -1)
        : rail;
    state = current.copyWith(browseDate: today, railStart: nextRail);
    _persist();
  }

  Future<void> _restore() async {
    try {
      if (_disposed) return;
      final prefs = await SharedPreferences.getInstance();
      if (_disposed) return;
      final today = r9Day(ref.read(r9ClockProvider));
      final browse = prefs.getInt(_prefsBrowse);
      final rail = prefs.getInt(_prefsRail);
      final mode = prefs.getInt(_prefsMode);
      final includeSubtasks = prefs.getBool(_prefsIncludeSubtasks);
      final calendarId = prefs.getInt(_prefsCalendar);
      final tagId = prefs.getInt(_prefsTag);
      final space = prefs.getString(_prefsSpace);
      final autonomy = prefs.getString(_prefsAutonomy);
      final planOpen = prefs.getBool(_prefsPlanOpen);
      final dockOrder = _parseDockOrder(prefs.getString(_prefsDockOrder));
      final detailPaneWidth = prefs.getDouble(_prefsDetailPaneWidth);
      final legacyDetailPaneWidth = int.tryParse(
        '${prefs.get(_prefsDetailPaneWidth) ?? ''}',
      )?.toDouble();
      final restoredDetailPane = detailPaneWidth ?? legacyDetailPaneWidth;
      final startView = parseStartView(prefs.getString(defaultTabPrefKey));
      _browsedThisSession =
          browse != null &&
          r9Day(DateTime.fromMillisecondsSinceEpoch(browse)) != today;
      var next = state.copyWith(dockOrder: dockOrder, startView: startView);
      if (browse != null) {
        final restored = r9Day(DateTime.fromMillisecondsSinceEpoch(browse));
        // Only a browse date saved on the previous civil day is a stale
        // "today"; an older saved date was an explicit past-day choice.
        next = next.copyWith(
          browseDate: restored.isBefore(r9AddDays(today, -1))
              ? restored
              : (restored.isBefore(today) ? today : restored),
        );
      }
      if (rail != null) {
        next = next.copyWith(
          railStart: r9Day(DateTime.fromMillisecondsSinceEpoch(rail)),
        );
      }
      if (mode != null && mode >= 0 && mode < R9TodoMode.values.length) {
        next = next.copyWith(todoMode: R9TodoMode.values[mode]);
      }
      if (includeSubtasks != null) {
        next = next.copyWith(includeSubtasks: includeSubtasks);
      }
      if (calendarId != null || tagId != null) {
        next = next.copyWith(calendarFilterId: calendarId, tagFilterId: tagId);
      }
      if (space != null && space.isNotEmpty) {
        next = next.copyWith(spaceFilter: space);
      }
      // An unknown saved token is ignored rather than guessed (§53).
      if (autonomy == aiAutonomyAutonomous ||
          autonomy == aiAutonomyHumanRequired) {
        next = next.copyWith(autonomyFilter: autonomy);
      }
      if (planOpen != null) next = next.copyWith(planOpen: planOpen);
      if (restoredDetailPane != null) {
        next = next.copyWith(
          detailPaneWidth: restoredDetailPane.isFinite
              ? restoredDetailPane
              : R9Workspace.defaultDetailPaneWidth,
        );
      }
      _restored = true;
      state = next;
    } catch (error) {
      debugPrint('workspace: restore failed: $error');
    }
  }

  void _persist() {
    final snapshot = state;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(
          _prefsBrowse,
          snapshot.browseDate.millisecondsSinceEpoch,
        );
        final rail = snapshot.railStart;
        if (rail != null) {
          await prefs.setInt(_prefsRail, rail.millisecondsSinceEpoch);
        }
        await prefs.setInt(_prefsMode, snapshot.todoMode.index);
        await prefs.setBool(
          _prefsIncludeSubtasks,
          snapshot.includeSubtasks,
        );
        final calendarId = snapshot.calendarFilterId;
        final tagId = snapshot.tagFilterId;
        if (calendarId == null) {
          await prefs.remove(_prefsCalendar);
        } else {
          await prefs.setInt(_prefsCalendar, calendarId);
        }
        if (tagId == null) {
          await prefs.remove(_prefsTag);
        } else {
          await prefs.setInt(_prefsTag, tagId);
        }
        final space = snapshot.spaceFilter;
        if (space == null || space.isEmpty) {
          await prefs.remove(_prefsSpace);
        } else {
          await prefs.setString(_prefsSpace, space);
        }
        final autonomy = snapshot.autonomyFilter;
        if (autonomy == null || autonomy.isEmpty) {
          await prefs.remove(_prefsAutonomy);
        } else {
          await prefs.setString(_prefsAutonomy, autonomy);
        }
        await prefs.setBool(_prefsPlanOpen, snapshot.planOpen);
        await prefs.setString(
          _prefsDockOrder,
          snapshot.dockOrder.map((view) => view.name).join(','),
        );
        await prefs.setDouble(_prefsDetailPaneWidth, snapshot.detailPaneWidth);
        await prefs.setString(defaultTabPrefKey, snapshot.startView.name);
      } catch (error) {
        debugPrint('workspace: save failed: $error');
      }
    }());
  }

  static List<R9View> _parseDockOrder(String? raw) {
    final parsed = <R9View>[];
    if (raw != null) {
      for (final part in raw.split(',')) {
        for (final view in R9View.values) {
          if (view.name == part && !parsed.contains(view)) parsed.add(view);
        }
      }
    }
    for (final view in R9Workspace.defaultDockOrder) {
      if (!parsed.contains(view)) parsed.add(view);
    }
    return parsed;
  }

  /// Sets the page the app opens on next launch and persists it immediately.
  void setStartView(R9View view) {
    if (state.startView == view) return;
    state = state.copyWith(startView: view);
    _persist();
  }

  /// Restores the default dock/top-bar order after a user reorder.
  void resetDockOrder() {
    if (listEquals(state.dockOrder, R9Workspace.defaultDockOrder)) return;
    state = state.copyWith(dockOrder: R9Workspace.defaultDockOrder);
    _persist();
  }

  /// Moves a bottom-navigation tab after a long-press drag or a desktop
  /// top-bar tab after a mouse drag, then persists the shared order.
  void reorderDock(int oldIndex, int newIndex) {
    reorderTabs(state.dockOrder, oldIndex, newIndex);
  }

  /// Moves a tab inside [visible] while every hidden view (for example `me`
  /// on the desktop top bar) keeps its slot. Desktop top-bar tabs and the
  /// mobile dock therefore share one persisted relative order.
  void reorderTabs(List<R9View> visible, int oldIndex, int newIndex) {
    final allowed = visible.toSet();
    final visibleOrder = [
      for (final view in state.dockOrder)
        if (allowed.contains(view)) view,
    ];
    if (visibleOrder.length != visible.length ||
        oldIndex < 0 ||
        oldIndex >= visibleOrder.length ||
        newIndex < 0 ||
        newIndex >= visibleOrder.length ||
        oldIndex == newIndex) {
      return;
    }
    final moved = visibleOrder.removeAt(oldIndex);
    visibleOrder.insert(newIndex, moved);
    var next = 0;
    final order = [
      for (final view in state.dockOrder)
        if (allowed.contains(view)) visibleOrder[next++] else view,
    ];
    state = state.copyWith(dockOrder: order);
    _persist();
  }

  /// Remembers the desktop detail pane width after an edge drag and persists
  /// it. The caller has already clamped it to the current window; renderers
  /// re-clamp for whatever window is showing so shrinking the window never
  /// overwrites the stored preference.
  void setDetailPaneWidth(double width) {
    if (!width.isFinite) return;
    final next = width.clamp(
      R9Size.detailPaneMinWidth,
      R9Size.detailPaneMaxWidth,
    );
    if ((state.detailPaneWidth - next).abs() < 0.01) return;
    state = state.copyWith(detailPaneWidth: next);
    _persist();
  }

  /// Restores the default detail pane width (400) and persists it.
  void resetDetailPaneWidth() =>
      setDetailPaneWidth(R9Workspace.defaultDetailPaneWidth);

  /// Direct top-level navigation (dock / top-bar tabs / deep links). Clears
  /// both any aux layer and the in-page back stack.
  void setView(R9View view) {
    state = state.copyWith(
      view: view,
      viewStack: const [],
      overlay: R9Overlay.none,
      todoDetailId: null,
      todoOccurrence: null,
      eventDetailId: null,
      eventOccurrenceStart: null,
    );
  }

  /// A jump from one workspace page to another (not a tab switch). Records
  /// the origin so system back returns there instead of exiting the app.
  void pushView(R9View view) {
    if (view == state.view) {
      state = state.copyWith(
        overlay: R9Overlay.none,
        todoDetailId: null,
        todoOccurrence: null,
        eventDetailId: null,
        eventOccurrenceStart: null,
      );
      return;
    }
    state = state.copyWith(
      view: view,
      viewStack: [...state.viewStack, state.view],
      overlay: R9Overlay.none,
      todoDetailId: null,
      todoOccurrence: null,
      eventDetailId: null,
      eventOccurrenceStart: null,
    );
  }

  /// Returns to the page that opened the current one. False when there is no
  /// in-page history to pop.
  bool popView() {
    if (state.viewStack.isEmpty) return false;
    final stack = [...state.viewStack];
    final previous = stack.removeLast();
    state = state.copyWith(
      view: previous,
      viewStack: stack,
      overlay: R9Overlay.none,
      todoDetailId: null,
      todoOccurrence: null,
      eventDetailId: null,
      eventOccurrenceStart: null,
    );
    return true;
  }

  void setBrowseDate(DateTime date) {
    _browsedThisSession = true;
    final day = r9Day(date);
    final start = state.railStart;
    // Keep the remembered week when the new day is still inside it; only
    // reshuffle when the browse date leaves the strip.
    final keep =
        start != null &&
        !day.isBefore(start) &&
        day.isBefore(r9AddDays(start, 7));
    state = state.copyWith(
      browseDate: day,
      railStart: keep ? start : r9AddDays(day, -1),
    );
    _persist();
  }

  void resetRailToToday() {
    _browsedThisSession = false;
    final today = r9Day(ref.read(r9ClockProvider));
    state = state.copyWith(
      browseDate: today,
      railStart: r9AddDays(today, -1),
    );
    _persist();
  }

  void setTodoMode(R9TodoMode mode) {
    state = state.copyWith(todoMode: mode, todoDetailId: null);
    _persist();
  }

  void setIncludeSubtasks(bool value) {
    if (state.includeSubtasks == value) return;
    state = state.copyWith(includeSubtasks: value);
    _persist();
  }

  void setPlanOpen(bool value) {
    state = state.copyWith(planOpen: value);
    _persist();
  }

  void openTodo(int id, {String? occurrence}) {
    state = state.copyWith(
      overlay: R9Overlay.none,
      todoDetailId: id,
      todoOccurrence: occurrence,
      eventDetailId: null,
      eventOccurrenceStart: null,
    );
  }

  void openEvent(int id, {DateTime? occurrenceStart}) {
    // `detail.js S.lastOcc`: remember the instance this event was viewed at so
    // the note's 回到本次 can restore it after a detour through the series.
    final seen = {...state.lastEventOccurrence};
    if (occurrenceStart != null) {
      seen[id] = occurrenceStart;
    } else {
      seen.remove(id);
    }
    state = state.copyWith(
      overlay: R9Overlay.none,
      eventDetailId: id,
      eventOccurrenceStart: occurrenceStart,
      lastEventOccurrence: seen,
      todoDetailId: null,
      todoOccurrence: null,
    );
  }

  /// `detail.js data-series` on an event: toggles between the series entry and
  /// the instance last viewed (or today's first occurrence when none is known).
  void toggleEventSeries(int id, {DateTime? fallbackOccurrence}) {
    final current = state.eventOccurrenceStart;
    final remembered = state.lastEventOccurrence[id] ?? fallbackOccurrence;
    if (current != null) {
      // Leaving the occurrence keeps it in lastEventOccurrence (set by
      // openEvent), so 回到本次 returns to exactly this date.
      state = state.copyWith(
        eventDetailId: id,
        eventOccurrenceStart: null,
        todoDetailId: null,
        todoOccurrence: null,
      );
      return;
    }
    if (remembered == null) return;
    state = state.copyWith(
      eventDetailId: id,
      eventOccurrenceStart: remembered,
      todoDetailId: null,
      todoOccurrence: null,
    );
  }

  void closeDetail() {
    // S35/H01: a detail opened from Search returns to the same Search — query,
    // selection and scroll — instead of dropping the user into the workspace.
    final search = ref.read(r9SearchProvider);
    if (search.returnPending) {
      ref.read(r9SearchProvider.notifier).consumeReturn();
      state = state.copyWith(
        overlay: R9Overlay.search,
        todoDetailId: null,
        todoOccurrence: null,
        eventDetailId: null,
        eventOccurrenceStart: null,
      );
      return;
    }
    state = state.copyWith(
      todoDetailId: null,
      todoOccurrence: null,
      eventDetailId: null,
      eventOccurrenceStart: null,
    );
  }

  void openOverlay(R9Overlay overlay, {String? settingsSection}) {
    state = state.copyWith(overlay: overlay, settingsSection: settingsSection);
  }

  /// Keeps the current Settings section in workspace state so system back and
  /// the header arrow can mirror the in-page breadcrumb.
  void setSettingsSection(String section) {
    state = state.copyWith(settingsSection: section);
  }

  void closeOverlay() {
    if (state.overlay == R9Overlay.search) {
      // Esc closes Search and forgets the query, exactly like `closeSearch`
      // without `keepReturn`. A return from Detail is the exception and is
      // consumed by `closeDetail`, not here.
      ref.read(r9SearchProvider.notifier).reset();
    }
    state = state.copyWith(overlay: R9Overlay.none);
  }

  /// Re-opens Search from a surface that came out of it (a search-created
  /// draft being closed, or a detail being closed). The query survives.
  void reopenSearch() {
    ref.read(r9SearchProvider.notifier).consumeReturn();
    state = state.copyWith(
      overlay: R9Overlay.search,
      todoDetailId: null,
      eventDetailId: null,
    );
  }

  /// Applies the filter sheet's selection. Omitted arguments clear the
  /// calendar/tag/autonomy filters; callers that remove one chip pass the
  /// filters that should stay.
  void setFilter({int? calendarId, int? tagId, String? autonomy}) {
    state = state.copyWith(
      calendarFilterId: calendarId,
      tagFilterId: tagId,
      autonomyFilter:
          autonomy == aiAutonomyAutonomous ||
              autonomy == aiAutonomyHumanRequired
          ? autonomy
          : null,
    );
    _persist();
  }

  /// Clears only the AI autonomy judgement filter; other filters stay.
  void clearAutonomyFilter() {
    if (state.autonomyFilter == null) return;
    state = state.copyWith(autonomyFilter: null);
    _persist();
  }

  void setSpaceFilter(String? slug) {
    final next = (slug == null || slug.isEmpty) ? null : slug;
    if (state.spaceFilter == next) return;
    state = state.copyWith(spaceFilter: next);
    _persist();
  }

  void clearFilter() {
    state = state.copyWith(
      calendarFilterId: null,
      tagFilterId: null,
      spaceFilter: null,
      autonomyFilter: null,
    );
    _persist();
  }

  void toggleGroup(String key, {bool fallback = true}) {
    final current = state.groupOpen(key, fallback: fallback);
    state = state.copyWith(
      expandedGroups: {...state.expandedGroups, key: !current},
    );
  }
}

final r9WorkspaceProvider = NotifierProvider<R9WorkspaceNotifier, R9Workspace>(
  R9WorkspaceNotifier.new,
);

/// Search's live session state.
///
/// The page itself is unmounted whenever Search closes, so the query, the
/// keyboard selection and the pending scroll offset must outlive it: that is
/// what makes "open a result, go back, land where you were" work (S33/S34/H01).
/// [returnPending] marks that a detail or a search-created draft is in front of
/// Search and closing it must come back here.
class R9SearchState {
  const R9SearchState({
    this.query = '',
    this.selected = -1,
    this.pendingScroll,
    this.returnPending = false,
    this.origin = R9View.today,
  });

  final String query;
  final int selected;
  final double? pendingScroll;
  final bool returnPending;

  /// The workspace Search was opened from. A created object lands there, not in
  /// whichever tab happens to be visible when the composer closes (C06/R16).
  final R9View origin;

  R9SearchState copyWith({
    String? query,
    int? selected,
    Object? pendingScroll = _unsetSearch,
    bool? returnPending,
    R9View? origin,
  }) => R9SearchState(
    query: query ?? this.query,
    selected: selected ?? this.selected,
    pendingScroll: identical(pendingScroll, _unsetSearch)
        ? this.pendingScroll
        : pendingScroll as double?,
    returnPending: returnPending ?? this.returnPending,
    origin: origin ?? this.origin,
  );
}

const Object _unsetSearch = Object();

class R9SearchNotifier extends Notifier<R9SearchState> {
  @override
  R9SearchState build() => const R9SearchState();

  /// Opening Search starts clean: no stale query, no stale selection.
  void open(R9View origin) => state = R9SearchState(origin: origin);

  void reset() => state = R9SearchState(origin: state.origin);

  void setQuery(String query) =>
      state = state.copyWith(query: query, selected: -1, pendingScroll: null);

  void setSelected(int selected) => state = state.copyWith(selected: selected);

  void remember({required double scroll}) =>
      state = state.copyWith(returnPending: true, pendingScroll: scroll);

  void consumeReturn() => state = state.copyWith(returnPending: false);

  void consumeScroll() => state = state.copyWith(pendingScroll: null);
}

final r9SearchProvider = NotifierProvider<R9SearchNotifier, R9SearchState>(
  R9SearchNotifier.new,
);

/// Single source of "now" for the R9 workspace: Now cards, the top-bar clock,
/// timeline now-lines, today's Action projection and the browse-date rollover.
/// The shell's 30s ticker and resume hook write this provider; nothing else
/// reads `DateTime.now()` directly for today's date.
final r9ClockProvider = StateProvider<DateTime>((ref) => DateTime.now());
