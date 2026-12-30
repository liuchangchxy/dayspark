import 'dart:async';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/security/privacy_lock_store.dart';
import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/database_provider.dart';
import '../../../domain/providers/desktop_widget_provider.dart'
    show kDesktopWidgetDefaultOpacityPercent, normalizeDesktopWidgetOpacity;
import '../../../domain/providers/locale_provider.dart' show appLocalePrefKey;
import '../../../domain/providers/reminders_provider.dart';
import '../../../domain/providers/tags_provider.dart';
import '../../../domain/providers/theme_provider.dart'
    show AppAccent, AppThemeStyle;
import '../../../domain/providers/todo_defaults_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/providers/todos_ui_prefs_provider.dart'
    show normalizeOverdueLookbackDays, todoOverdueLookbackPrefKey;
import '../../../domain/records/record_scope.dart';
import '../../../domain/utils/default_calendar.dart';
import '../../../domain/utils/due_semantics.dart';
import '../inline_tags.dart';
import 'desktop_widget_app.dart';
import 'desktop_widget_data.dart';

/// MethodChannel between the floating widget engine and the runner's
/// `DesktopWidgetManager` (windows/runner/desktop_widget_window.cpp).
const MethodChannel desktopWidgetChannel = MethodChannel(
  'com.dayspark.app/desktop_widget',
);

/// Top-level entrypoint for the floating widget's Flutter engine. It is
/// called by the runner through `DartProject::set_dart_entrypoint`; the
/// function must stay in the same Dart library as `main()` (re-exported from
/// `lib/main.dart` with `@pragma('vm:entry-point')`).
///
/// The second engine has no C++ plugin registration; it only uses pure-Dart
/// plugins (shared_preferences/path_provider) and the shared SQLite file.
Future<void> runDesktopWidgetEntry(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final instanceId = args.isNotEmpty && args.first.isNotEmpty
      ? args.first
      : 'primary';
  var locale = WidgetsBinding.instance.platformDispatcher.locale;
  try {
    final prefs = await SharedPreferences.getInstance();
    final code = prefs.getString(appLocalePrefKey);
    if (code != null && code.isNotEmpty) locale = Locale(code);
  } on Object catch (error) {
    debugPrint('desktop_widget: locale read failed: $error');
  }
  setDesktopWidgetLocale(locale);

  final db = AppDatabase.forExecutor(_openWidgetDatabase());
  final container = ProviderContainer(
    overrides: [databaseProvider.overrideWithValue(db)],
  );
  var appearance = (
    mode: ThemeMode.system,
    accent: AppAccent.terracotta,
    style: AppThemeStyle.paper,
    textScale: 1.0,
  );
  try {
    final read = await readDesktopWidgetAppearance();
    appearance = (
      mode: read.mode,
      accent: read.accent,
      style: read.style,
      textScale: read.textScale,
    );
  } on Object catch (error) {
    debugPrint('desktop_widget: appearance read failed: $error');
  }
  final initialAppearance = DesktopWidgetAppearance(
    locale: locale,
    themeMode: appearance.mode,
    accent: appearance.accent,
    style: appearance.style,
    textScale: appearance.textScale,
  );
  final appearanceNotifier = ValueNotifier<DesktopWidgetAppearance>(
    initialAppearance,
  );
  final controller = WidgetEngineController(
    instanceId: instanceId,
    db: db,
    container: container,
    appearanceNotifier: appearanceNotifier,
  );
  controller.attachChannel();
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: DesktopWidgetApp(
        controller: controller,
        locale: initialAppearance.locale,
        themeMode: initialAppearance.themeMode,
        accent: initialAppearance.accent,
        style: initialAppearance.style,
        textScale: initialAppearance.textScale,
        appearanceListenable: appearanceNotifier,
      ),
    ),
  );
}

/// Separate SQLite connection for the widget engine. `busy_timeout` makes
/// short writes wait for the main engine's transaction instead of failing
/// with SQLITE_BUSY.
QueryExecutor _openWidgetDatabase() {
  return driftDatabase(
    name: 'calendar_todo',
    native: DriftNativeOptions(
      setup: (db) {
        db.execute('PRAGMA busy_timeout = 5000');
      },
    ),
  );
}

/// Quick-add and completion actions for the widget engine. Both go through
/// the normal domain writers (`createTodoProvider`/`toggleTodoProvider` and
/// friends), never raw table writes, so reminders, tags and the sync outbox
/// stay consistent.
class DesktopWidgetActions {
  DesktopWidgetActions({required this.db, required this.container});

  final AppDatabase db;
  final ProviderContainer container;

  /// Creates a to-do due today from free text, honouring inline `#tags` and
  /// the default reminder preference, mirroring the main composer's quick-add.
  Future<int?> quickAdd(String rawText, {DateTime? now}) async {
    final inline = parseR9InlineTags(rawText);
    final title = inline.cleanTitle;
    if (title.isEmpty) return null;
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    final calendars = await db.select(db.calendars).get();
    final calendar = resolveDefaultCalendar(calendars);
    if (calendar == null) return null;
    final defaultReminder = defaultReminderFor(
      anchor: today,
      minutesOfDay: await readDefaultReminderMinutes(),
      now: clock,
    );
    final createTodo = container.read(createTodoProvider);
    final createTag = container.read(createTagProvider);
    final addTagToTodo = container.read(addTagToTodoProvider);
    final createReminder = container.read(createReminderProvider);
    late final int todoId;
    await RecordScope.run(db, (tx) async {
      todoId = await createTodo(
        calendarId: calendar.id,
        summary: title,
        priority: 0,
        status: 'NEEDS-ACTION',
        dueDate: dueValueFor(today, withTime: false),
        dueHasTime: dueKindFor(today, withTime: false),
      );
      if (inline.names.isNotEmpty) {
        final tags = await db.select(db.tags).get();
        final idByName = {
          for (final tag in tags) tag.name.toLowerCase(): tag.id,
        };
        for (final name in inline.names) {
          var tagId = idByName[name.toLowerCase()];
          if (tagId == null) {
            tagId = await createTag(name: name);
            idByName[name.toLowerCase()] = tagId;
          }
          await addTagToTodo(todoId: todoId, tagId: tagId);
        }
      }
      if (defaultReminder != null) {
        await createReminder(
          parentType: 'todo',
          parentId: todoId,
          triggerTime: defaultReminder,
        );
      }
    });
    return todoId;
  }

  /// Completes or reopens [row] through `toggleTodoProvider`. Returns true
  /// when the write succeeded.
  Future<bool> toggle(DesktopWidgetRow row) async {
    final toggle = container.read(toggleTodoProvider);
    try {
      await toggle(
        id: row.todoId,
        isCompleted: !row.completed,
        occurrenceId: row.isRecurring ? row.occurrenceId : null,
      );
      return true;
    } on Object catch (error) {
      debugPrint('desktop_widget: toggle failed: $error');
      return false;
    }
  }
}

/// Real controller used inside the floating widget engine. It serves data from
/// the shared database and forwards window commands to the native host.
class WidgetEngineController extends ChangeNotifier
    implements DesktopWidgetController {
  WidgetEngineController({
    required this.instanceId,
    required this.db,
    required this.container,
    this.appearanceNotifier,
    Future<bool> Function()? readInitialLocked,
  }) : actions = DesktopWidgetActions(db: db, container: container),
       _readInitialLocked = readInitialLocked ?? _defaultReadInitialLocked;

  final String instanceId;
  final AppDatabase db;
  final ProviderContainer container;
  final DesktopWidgetActions actions;
  final ValueNotifier<DesktopWidgetAppearance>? appearanceNotifier;
  final Future<bool> Function() _readInitialLocked;

  static Future<bool> _defaultReadInitialLocked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return const PrivacyLockStore().isLocked();
  }

  bool _alwaysOnTop = true;
  int _opacityPercent = kDesktopWidgetDefaultOpacityPercent;
  // Fail closed until persisted lock state or an explicit host message confirms
  // unlocked, preventing plaintext flash on cold start while locked.
  bool _locked = true;
  bool _lockResolved = false;
  Future<bool>? _lockResolveFuture;
  int _overdueLookbackDays = 30;
  int _dataRevision = 0;
  bool _disposed = false;

  Future<bool> _ensureLockResolved() {
    if (_lockResolved) return Future<bool>.value(_locked);
    return _lockResolveFuture ??= () async {
      var locked = true;
      try {
        locked = await _readInitialLocked();
      } on Object catch (error) {
        debugPrint('desktop_widget: lock state read failed: $error');
        locked = true;
      }
      if (!_lockResolved) {
        _locked = locked;
        _lockResolved = true;
      }
      return _locked;
    }();
  }

  @override
  bool get alwaysOnTop => _alwaysOnTop;

  @override
  int get opacityPercent => _opacityPercent;

  @override
  int get dataRevision => _dataRevision;

  void attachChannel() {
    desktopWidgetChannel.setMethodCallHandler((call) async {
      final args = call.arguments;
      final map = args is Map ? args : const <Object?, Object?>{};
      switch (call.method) {
        case 'setOpacity':
          final value = map['opacityPercent'];
          if (value is int) {
            final percent = normalizeDesktopWidgetOpacity(
              value,
              fallback: _opacityPercent,
            );
            if (percent != _opacityPercent) {
              _opacityPercent = percent;
              _notifyStateOnly();
            }
          }
        case 'state':
          final lockChanged = _applyHostState(map);
          if (lockChanged) _notifyDataChanged();
        case 'setLocked':
          final value = map['locked'];
          if (value is bool && (!_lockResolved || value != _locked)) {
            _locked = value;
            _lockResolved = true;
            _notifyDataChanged();
          }
        case 'refresh':
          unawaited(_reloadAndNotify());
      }
      return null;
    });
    unawaited(_requestInitialState());
  }

  Future<void> _requestInitialState() async {
    try {
      final raw = await desktopWidgetChannel.invokeMethod<Object?>('ready');
      if (_disposed || raw is! Map) return;
      final lockChanged = _applyHostState(raw);
      if (lockChanged) _notifyDataChanged();
    } on MissingPluginException {
      // Tests / unsupported hosts.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: ready failed: $error');
    }
  }

  /// Applies host-owned window state (`alwaysOnTop`, `locked`,
  /// `opacityPercent`). Returns true when lock state changed and snapshot data
  /// must be reloaded.
  bool _applyHostState(Map<Object?, Object?> map) {
    var stateChanged = false;
    var lockChanged = false;
    if (map['alwaysOnTop'] is bool) {
      final next = map['alwaysOnTop'] as bool;
      if (next != _alwaysOnTop) {
        _alwaysOnTop = next;
        stateChanged = true;
      }
    }
    if (map['locked'] is bool) {
      final next = map['locked'] as bool;
      if (!_lockResolved || next != _locked) {
        _locked = next;
        _lockResolved = true;
        stateChanged = true;
        lockChanged = true;
      }
    }
    if (map['opacityPercent'] is int) {
      final next = normalizeDesktopWidgetOpacity(
        map['opacityPercent'] as int,
        fallback: _opacityPercent,
      );
      if (next != _opacityPercent) {
        _opacityPercent = next;
        stateChanged = true;
      }
    }
    if (stateChanged && !lockChanged) {
      _notifyStateOnly();
    }
    return lockChanged;
  }

  Future<void> _reloadAndNotify() async {
    if (_disposed) return;
    await _reloadAppearanceAndLocale();
    _notifyDataChanged();
  }

  Future<void> _reloadAppearanceAndLocale() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final code = prefs.getString(appLocalePrefKey);
      final locale = (code != null && code.isNotEmpty)
          ? Locale(code)
          : WidgetsBinding.instance.platformDispatcher.locale;
      final read = await readDesktopWidgetAppearance(prefs: prefs);
      if (_disposed) return;
      setDesktopWidgetLocale(locale);
      final notifier = appearanceNotifier;
      final next = DesktopWidgetAppearance(
        locale: locale,
        themeMode: read.mode,
        accent: read.accent,
        style: read.style,
        textScale: read.textScale,
      );
      if (notifier != null && notifier.value != next) {
        notifier.value = next;
      }
    } on Object catch (error) {
      debugPrint('desktop_widget: appearance reload failed: $error');
    }
  }

  void _notifyStateOnly() {
    if (_disposed) return;
    notifyListeners();
  }

  void _notifyDataChanged() {
    if (_disposed) return;
    _dataRevision++;
    notifyListeners();
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await desktopWidgetChannel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Tests / unsupported hosts.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: $method failed: $error');
    }
  }

  @override
  Future<DesktopWidgetSnapshot> loadSnapshot() async {
    final now = DateTime.now();
    await _ensureLockResolved();
    if (_locked) return DesktopWidgetSnapshot.locked(now);
    try {
      final prefs = await SharedPreferences.getInstance();
      _overdueLookbackDays = normalizeOverdueLookbackDays(
        prefs.getInt(todoOverdueLookbackPrefKey),
      );
    } on Object {
      // Keep the default lookback.
    }
    return fetchDesktopWidgetSnapshot(
      db,
      now: now,
      locked: false,
      overdueLookbackDays: _overdueLookbackDays,
    );
  }

  @override
  Future<bool> toggle(DesktopWidgetRow row) async {
    await _ensureLockResolved();
    if (_locked) return false;
    final ok = await actions.toggle(row);
    if (ok) {
      await _invoke('notifyDataChanged');
      _notifyDataChanged();
    }
    return ok;
  }

  @override
  Future<bool> quickAdd(String text) async {
    await _ensureLockResolved();
    if (_locked) return false;
    try {
      final id = await actions.quickAdd(text);
      if (id == null) return false;
      await _invoke('notifyDataChanged');
      _notifyDataChanged();
      return true;
    } on Object catch (error) {
      debugPrint('desktop_widget: quick add failed: $error');
      return false;
    }
  }

  @override
  Future<void> setAlwaysOnTop(bool value) async {
    if (_alwaysOnTop == value) return;
    _alwaysOnTop = value;
    _notifyStateOnly();
    await _invoke('setAlwaysOnTop', {'value': value});
  }

  @override
  Future<void> setOpacity(int percent, {bool persist = true}) async {
    final next = normalizeDesktopWidgetOpacity(
      percent,
      fallback: _opacityPercent,
    );
    final changed = next != _opacityPercent;
    if (!changed && !persist) return;
    if (changed) {
      _opacityPercent = next;
      _notifyStateOnly();
    }
    await _invoke('setOpacity', {
      'opacityPercent': next,
      'persist': persist,
    });
  }

  @override
  Future<void> close() => _invoke('close');

  @override
  Future<void> openMain({String? location}) =>
      _invoke('openMain', {'location': location ?? ''});

  @override
  Future<void> startDrag() => _invoke('startDrag');

  @override
  Future<void> startResize(DesktopWidgetResizeEdge edge) =>
      _invoke('startResize', {'edge': edge.name});

  @override
  void dispose() {
    _disposed = true;
    desktopWidgetChannel.setMethodCallHandler(null);
    super.dispose();
  }
}
