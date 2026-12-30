import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show Locale, Rect, ThemeMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/router/app_router.dart';
import '../../../domain/providers/database_provider.dart';
import '../../../domain/providers/desktop_widget_provider.dart';
import '../../../domain/providers/locale_provider.dart';
import '../../../domain/providers/privacy_lock_provider.dart';
import '../../../domain/providers/record_bus_provider.dart';
import '../../../domain/providers/theme_provider.dart';
import '../../../infrastructure/platform/desktop_shell_service.dart';
import '../../../infrastructure/platform/desktop_widget_service.dart';
import '../../../infrastructure/platform/home_widget_interactivity.dart'
    show widgetDeepLinkLocation;

/// Main-engine owner of the desktop floating widget lifecycle.
///
/// It mirrors the user's on/off switch and the P3-1 instance list to the
/// native host, keeps every native window's lock state and data in sync with
/// the main app, and persists each window's geometry. Mounted once for the
/// app's lifetime from `homeWidgetAutoRefreshProvider`.
final desktopWidgetRuntimeProvider = Provider<DesktopWidgetRuntime>((ref) {
  final runtime = DesktopWidgetRuntime(ref);
  ref.onDispose(runtime.dispose);
  runtime.start();
  return runtime;
});

class DesktopWidgetRuntime {
  DesktopWidgetRuntime(this._ref);

  final Ref _ref;
  bool _started = false;
  bool _disposed = false;
  bool _restored = false;
  bool _enabled = false;
  bool _supported = false;
  bool _applyingRemoteOpacity = false;
  int? _lastHostOpacity;
  Future<void>? _restoreFuture;
  DesktopWidgetHostService? _hostService;

  /// Instance ids the native host currently shows (mirrors `show`/`hide`).
  final Set<String> _visibleIds = <String>{};
  Timer? _refreshDebounce;
  StreamSubscription<void>? _busSubscription;
  Future<void> _syncTail = Future<void>.value();
  final List<ProviderSubscription<Object?>> _subscriptions = [];

  DesktopWidgetHostService get _host =>
      _hostService ?? _ref.read(desktopWidgetHostServiceProvider);

  DesktopWidgetStateNotifier get _stateNotifier =>
      _ref.read(desktopWidgetStateProvider.notifier);

  bool get isSupported => _supported;

  /// Completes once the persisted state has been restored and every queued
  /// host reconciliation has finished. Tests await this instead of pumping
  /// arbitrary delays.
  Future<void> get settled async {
    await _ensureRestored();
    await _syncTail;
  }

  void start() {
    if (_started || _disposed) return;
    _started = true;
    _supported = _ref.read(desktopWidgetSupportedProvider);
    if (!_supported) return;
    final host = _ref.read(desktopWidgetHostServiceProvider);
    _hostService = host;
    host.setCallbacks(
      DesktopWidgetHostCallbacks(
        onBoundsChanged: _onBoundsChanged,
        onAlwaysOnTopChanged: _onAlwaysOnTopChanged,
        onClose: _onClose,
        onOpenMain: _onOpenMain,
        onOpacityChanged: _onOpacityChanged,
        onDataChanged: _onDataChanged,
      ),
    );
    _subscriptions.add(
      _ref.listen<bool>(desktopWidgetEnabledProvider, (_, next) {
        _enabled = next;
        unawaited(_sync());
      }),
    );
    _subscriptions.add(
      _ref.listen<PrivacyLockState>(privacyLockProvider, (_, next) {
        unawaited(host.setLocked(next.locked));
      }),
    );
    _subscriptions.add(
      _ref.listen<ThemeMode>(themeModeProvider, (_, _) => _scheduleRefresh()),
    );
    _subscriptions.add(
      _ref.listen<AppAccent>(themeColorProvider, (_, _) => _scheduleRefresh()),
    );
    _subscriptions.add(
      _ref.listen<AppThemeStyle>(
        themeStyleProvider,
        (_, _) => _scheduleRefresh(),
      ),
    );
    _subscriptions.add(
      _ref.listen<TextScaleOption>(
        textScaleOptionProvider,
        (_, _) => _scheduleRefresh(),
      ),
    );
    _subscriptions.add(
      _ref.listen<Locale?>(localeProvider, (_, _) => _scheduleRefresh()),
    );
    _subscriptions.add(
      _ref.listen<int>(desktopWidgetOpacityProvider, (_, next) {
        if (!_restored || _applyingRemoteOpacity) return;
        unawaited(_setOpacity(next));
      }),
    );
    _busSubscription = _ref
        .watch(recordBusProvider)
        .changes
        .listen((_) => _scheduleRefresh());
    unawaited(_ensureRestored());
  }

  /// Loads the persisted instance list and switch before any host call.
  Future<void> _ensureRestored() {
    if (_restored) return Future<void>.value();
    final existing = _restoreFuture;
    if (existing != null) return existing;
    final future = _restore();
    _restoreFuture = future;
    return future;
  }

  Future<void> _restore() async {
    await _stateNotifier.loaded();
    await _ref.read(desktopWidgetOpacityProvider.notifier).loaded();
    // The switch notifier loads its persisted value in a microtask; wait for
    // it to settle before reading, so a stored `true` is not missed here.
    await Future<void>.delayed(Duration.zero);
    if (_disposed) return;
    var enabled = _ref.read(desktopWidgetEnabledProvider);
    if (!enabled) {
      try {
        final prefs = await SharedPreferences.getInstance();
        enabled = prefs.getBool(kDesktopWidgetEnabledPrefKey) ?? false;
      } on Object {
        // Fall back to the notifier's state.
      }
    }
    if (_disposed) return;
    // Keep the switch provider aligned with the persisted value so the
    // Settings toggle and the runtime never disagree after launch. The
    // listener is already registered, so this set also queues the sync below.
    if (enabled && !_ref.read(desktopWidgetEnabledProvider)) {
      await _ref.read(desktopWidgetEnabledProvider.notifier).set(true);
    }
    _enabled = enabled;
    _restored = true;
    await _sync();
  }

  /// Serializes host reconciliation and state mutations so overlapping
  /// triggers (switch, list edits, close, remove, boot restore) can never
  /// interleave show/hide calls or overwrite newer state.
  Future<T?> _enqueue<T>(
    String label,
    Future<T> Function() action, {
    T? fallback,
  }) {
    final completer = Completer<T?>();
    final next = _syncTail
        .then((_) async {
          final result = await action();
          if (!completer.isCompleted) completer.complete(result);
        })
        .catchError((Object error) {
          debugPrint('desktop_widget: $label failed: $error');
          if (!completer.isCompleted) completer.complete(fallback);
        });
    _syncTail = next;
    return completer.future;
  }

  Future<void> _sync() => _enqueue<void>('sync', _syncNow);

  Future<void> _syncNow() async {
    if (_disposed || !_supported || !_restored) return;
    final notifier = _stateNotifier;
    var state = notifier.current;
    final createdSlotIds = <String>{};

    final desired = <String>[];
    if (_enabled) {
      var visible = state.visibleInstances;
      if (visible.isEmpty) {
        // First run, or every panel was closed and the switch is being turned
        // back on: re-show an existing hidden instance when there is one,
        // otherwise add the next free slot (primary first).
        final hidden = [
          for (final instance in state.instances)
            if (!instance.visible) instance,
        ];
        final id = hidden.isNotEmpty
            ? hidden.first.id
            : state.nextInstanceId() ?? kPrimaryDesktopWidgetId;
        final existing = state.byId(id);
        // A hidden instance keeps its remembered geometry; a brand-new slot
        // is materialized in the show loop below at its default placement.
        if (existing != null) {
          state = state.upsert(existing.copyWith(visible: true));
          notifier.replace(state);
          visible = state.visibleInstances;
        } else {
          createdSlotIds.add(id);
          visible = [
            ...state.visibleInstances,
            DesktopWidgetInstance(
              id: id,
              x: 0,
              y: 0,
              width: kDesktopWidgetDefaultSize.width,
              height: kDesktopWidgetDefaultSize.height,
              visible: true,
            ),
          ];
        }
      }
      desired.addAll(visible.map((instance) => instance.id));
    }

    for (final id in _visibleIds.toList()) {
      if (!desired.contains(id)) {
        await _host.hide(id: id);
        _visibleIds.remove(id);
        if (_disposed) return;
      }
    }

    if (desired.isNotEmpty) {
      final workArea = await _workArea();
      if (_disposed || !_enabled) return;
      final locked = _ref.read(privacyLockProvider).locked;
      for (final id in desired) {
        if (_disposed || !_enabled) return;
        // Re-read after every await so concurrent callbacks (bounds/pin) or
        // deletions are never overwritten or resurrected from a stale snapshot.
        final current = notifier.current;
        final saved = current.byId(id);
        if (saved == null && !createdSlotIds.contains(id)) continue;
        if (saved != null && !saved.visible) continue;
        final bounds = restoreDesktopWidgetBounds(current, workArea, id: id);
        final alwaysOnTop = saved?.alwaysOnTop ?? true;
        if (saved == null ||
            saved.x != bounds.left ||
            saved.y != bounds.top ||
            saved.width != bounds.width ||
            saved.height != bounds.height ||
            !saved.visible) {
          final base =
              saved ??
              DesktopWidgetInstance(
                id: id,
                x: bounds.left,
                y: bounds.top,
                width: bounds.width,
                height: bounds.height,
              );
          notifier.replace(
            current.upsert(
              base.copyWith(
                x: bounds.left,
                y: bounds.top,
                width: bounds.width,
                height: bounds.height,
                visible: true,
              ),
            ),
          );
          createdSlotIds.remove(id);
        }
        // The host only needs a show call when the window is not already on
        // screen; repeated syncs (switch restore racing a list edit) then
        // cannot re-show the same panel twice.
        if (!_visibleIds.contains(id)) {
          final opacityPercent = _ref.read(desktopWidgetOpacityProvider);
          _lastHostOpacity = opacityPercent;
          await _host.show(
            id: id,
            bounds: bounds,
            alwaysOnTop: alwaysOnTop,
            locked: locked,
            opacityPercent: opacityPercent,
          );
          _visibleIds.add(id);
        }
      }
    }
  }

  /// Adds a new floating panel (P3-1) and turns the widget on when needed.
  /// Returns the new instance id, or null at the three-panel cap or when the
  /// desktop host is unsupported.
  Future<String?> addInstance() async {
    if (_disposed || !_supported) return null;
    await _ensureRestored();
    if (_disposed) return null;
    return _enqueue<String?>('addInstance', () async {
      if (_disposed || !_supported || !_restored) return null;
      final notifier = _stateNotifier;
      final current = notifier.current;
      final id = current.nextInstanceId();
      if (id == null) return null;
      final workArea = await _workArea();
      if (_disposed) return null;
      final latest = notifier.current;
      final resolvedId = latest.byId(id) == null ? id : latest.nextInstanceId();
      if (resolvedId == null) return null;
      final bounds = defaultDesktopWidgetBoundsForSlot(
        workArea,
        desktopWidgetSlotFor(resolvedId),
      );
      final instance = DesktopWidgetInstance(
        id: resolvedId,
        x: bounds.left,
        y: bounds.top,
        width: bounds.width,
        height: bounds.height,
        alwaysOnTop: true,
        visible: true,
      );
      notifier.replace(latest.upsert(instance));
      _enabled = true;
      final enabled = _ref.read(desktopWidgetEnabledProvider.notifier);
      await enabled.set(true);
      await _syncNow();
      return resolvedId;
    });
  }

  /// Shows or hides one instance from the Settings list.
  Future<void> setInstanceVisible(String id, bool visible) async {
    if (_disposed || !_supported) return;
    await _ensureRestored();
    if (_disposed) return;
    await _enqueue<void>('setInstanceVisible', () async {
      if (_disposed || !_supported || !_restored) return;
      final notifier = _stateNotifier;
      final current = notifier.current;
      final existing = current.byId(id);
      if (existing == null || existing.visible == visible) return;
      final next = current.upsert(existing.copyWith(visible: visible));
      notifier.replace(next);
      final enabled = _ref.read(desktopWidgetEnabledProvider.notifier);
      if (visible) {
        _enabled = true;
        await enabled.set(true);
      } else if (next.visibleInstances.isEmpty) {
        _enabled = false;
        await enabled.set(false);
      }
      await _syncNow();
    });
  }

  /// Removes one instance (P3-1). The native window is hidden immediately and
  /// its geometry is forgotten; removing the last visible instance turns the
  /// widget switch off.
  Future<void> removeInstance(String id) async {
    if (_disposed || !_supported) return;
    await _ensureRestored();
    if (_disposed) return;
    await _enqueue<void>('removeInstance', () async {
      if (_disposed || !_supported || !_restored) return;
      final notifier = _stateNotifier;
      final current = notifier.current;
      if (current.byId(id) == null) return;
      final updated = current.remove(id);
      notifier.replace(updated);
      if (_visibleIds.contains(id)) {
        await _host.hide(id: id);
        _visibleIds.remove(id);
      }
      if (updated.visibleInstances.isEmpty &&
          _ref.read(desktopWidgetEnabledProvider)) {
        _enabled = false;
        await _ref.read(desktopWidgetEnabledProvider.notifier).set(false);
      }
      await _syncNow();
    });
  }

  Future<Rect> _workArea() async {
    try {
      return await _ref.read(desktopWidgetWorkAreaProvider)();
    } on Object catch (error) {
      debugPrint('desktop_widget: work area failed: $error');
      return const Rect.fromLTWH(0, 0, 1280, 720);
    }
  }

  void _onBoundsChanged(DesktopWidgetBoundsUpdate update) {
    final current = _stateNotifier.current;
    final existing = current.byId(update.id);
    if (existing == null) return;
    final next = current.upsert(
      existing.copyWith(
        x: update.bounds.left,
        y: update.bounds.top,
        width: update.bounds.width,
        height: update.bounds.height,
      ),
    );
    _stateNotifier.replace(next);
  }

  void _onAlwaysOnTopChanged(String id, bool alwaysOnTop) {
    final current = _stateNotifier.current;
    final existing = current.byId(id);
    if (existing == null) return;
    _stateNotifier.replace(
      current.upsert(existing.copyWith(alwaysOnTop: alwaysOnTop)),
    );
  }

  void _onClose(String id) {
    if (_disposed || !_supported) return;
    unawaited(
      _enqueue<void>('onClose', () async {
        if (_disposed || !_supported || !_restored) return;
        final current = _stateNotifier.current;
        final existing = current.byId(id);
        if (existing == null) return;
        _visibleIds.remove(id);
        final next = current.upsert(existing.copyWith(visible: false));
        _stateNotifier.replace(next);
        if (next.visibleInstances.isEmpty &&
            _ref.read(desktopWidgetEnabledProvider)) {
          _enabled = false;
          await _ref.read(desktopWidgetEnabledProvider.notifier).set(false);
        }
        await _syncNow();
      }),
    );
  }

  Future<void> _onOpenMain(String location) async {
    final shell = _ref.read(desktopShellServiceProvider);
    await shell.showMainWindow();
    await _ref.read(privacyLockProvider.notifier).waitUntilUnlocked();
    if (_disposed) return;
    final uri = Uri.tryParse(location);
    final target = uri == null ? null : widgetDeepLinkLocation(uri);
    if (target != null) AppRouter.router.go(target);
  }

  /// Applies [percent] (clamped to 25..100) to every floating panel and
  /// persists it for the next launch when [persist] is true. Queued on the
  /// host sync tail without duplicating listener-triggered calls.
  Future<void> setOpacity(int percent, {bool persist = true}) async {
    final safe = normalizeDesktopWidgetOpacity(percent);
    final notifier = _ref.read(desktopWidgetOpacityProvider.notifier);
    if (persist) {
      await notifier.set(safe);
    } else {
      notifier.preview(safe);
    }
    if (_disposed || !_supported) return;
    await _setOpacity(safe);
    await _syncTail;
  }

  Future<void> _setOpacity(int percent) {
    final safe = normalizeDesktopWidgetOpacity(percent);
    if (_lastHostOpacity == safe) return Future<void>.value();
    _lastHostOpacity = safe;
    return _enqueue<void>('setOpacity', () => _host.setOpacity(safe));
  }

  void _onOpacityChanged(String id, int opacityPercent, bool persist) {
    if (_disposed || !_supported) return;
    final safe = normalizeDesktopWidgetOpacity(opacityPercent);
    _lastHostOpacity = safe;
    final notifier = _ref.read(desktopWidgetOpacityProvider.notifier);
    _applyingRemoteOpacity = true;
    try {
      notifier.preview(safe);
    } finally {
      _applyingRemoteOpacity = false;
    }
    if (!persist) return;
    unawaited(
      _enqueue<void>('onOpacityChanged', () async {
        _applyingRemoteOpacity = true;
        try {
          await notifier.set(safe);
        } finally {
          _applyingRemoteOpacity = false;
        }
      }),
    );
  }

  void _onDataChanged() {
    // The widget engine wrote through the domain writers on its own
    // connection. Mark the touched tables updated on the main engine's Drift
    // instance so Today/Todo/Calendar/Planning streams refresh immediately,
    // and converge notifications since the reminder reconciler only listens
    // to the main engine's record bus.
    final db = _ref.read(databaseProvider);
    db.markTablesUpdated({
      db.todos,
      db.events,
      db.taskInstanceStates,
      db.taskAllocations,
      db.tags,
      db.todoTags,
      db.reminders,
    });
    final reconciler = _ref.read(reminderReconcilerProvider);
    unawaited(reconciler.reconcileAll());
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (_disposed || !_supported) return;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_disposed || _visibleIds.isEmpty) return;
      unawaited(_host.refresh());
    });
  }

  void dispose() {
    _disposed = true;
    _refreshDebounce?.cancel();
    _busSubscription?.cancel();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    final host = _hostService;
    if (_supported && host != null) {
      host.setCallbacks(null);
      if (_visibleIds.isNotEmpty) {
        _visibleIds.clear();
        unawaited(host.hide());
      }
    }
  }
}
