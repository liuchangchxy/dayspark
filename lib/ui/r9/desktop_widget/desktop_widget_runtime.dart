import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/widgets.dart' show Rect;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/router/app_router.dart';
import '../../../domain/providers/desktop_widget_provider.dart';
import '../../../domain/providers/privacy_lock_provider.dart';
import '../../../domain/providers/record_bus_provider.dart';
import '../../../infrastructure/platform/desktop_shell_service.dart';
import '../../../infrastructure/platform/desktop_widget_service.dart';
import '../../../infrastructure/platform/home_widget_interactivity.dart'
    show widgetDeepLinkLocation;

/// Main-engine owner of the desktop floating widget lifecycle.
///
/// It mirrors the user's on/off switch to the native host, keeps the native
/// window's lock state and data in sync with the main app, and persists the
/// window's geometry. Mounted once for the app's lifetime from
/// `homeWidgetAutoRefreshProvider`.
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
  bool _visible = false;
  bool _supported = false;
  DesktopWidgetHostService? _hostService;
  DesktopWidgetState _state = DesktopWidgetState.empty;
  Timer? _refreshDebounce;
  StreamSubscription<void>? _busSubscription;
  final List<ProviderSubscription<Object?>> _subscriptions = [];

  DesktopWidgetHostService get _host =>
      _hostService ?? _ref.read(desktopWidgetHostServiceProvider);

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
        onDataChanged: _onDataChanged,
      ),
    );
    _subscriptions.add(
      _ref.listen<bool>(desktopWidgetEnabledProvider, (_, next) {
        if (next) {
          unawaited(_show());
        } else {
          unawaited(_hide());
        }
      }),
    );
    _subscriptions.add(
      _ref.listen<PrivacyLockState>(privacyLockProvider, (_, next) {
        unawaited(host.setLocked(next.locked));
      }),
    );
    _busSubscription = _ref
        .watch(recordBusProvider)
        .changes
        .listen((_) => _scheduleRefresh());
    unawaited(_restore());
  }

  Future<void> _restore() async {
    _state = await readDesktopWidgetState();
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
    if (enabled) await _show();
  }

  Future<void> _show() async {
    if (_disposed || !_supported) return;
    if (_visible) return;
    final workArea = await _workArea();
    final saved = _state.primary;
    final bounds = restoreDesktopWidgetBounds(_state, workArea);
    final alwaysOnTop = saved?.alwaysOnTop ?? true;
    _state = _state.upsert(
      DesktopWidgetInstance(
        id: kPrimaryDesktopWidgetId,
        x: bounds.left,
        y: bounds.top,
        width: bounds.width,
        height: bounds.height,
        alwaysOnTop: alwaysOnTop,
        visible: true,
      ),
    );
    await _host.show(
      id: kPrimaryDesktopWidgetId,
      bounds: bounds,
      alwaysOnTop: alwaysOnTop,
      locked: _ref.read(privacyLockProvider).locked,
    );
    _visible = true;
  }

  Future<void> _hide() async {
    if (_disposed || !_supported) return;
    if (!_visible) return;
    _visible = false;
    await _host.hide();
  }

  Future<Rect> _workArea() async {
    try {
      final display = await screenRetriever.getPrimaryDisplay();
      final position = display.visiblePosition;
      final size = display.visibleSize;
      if (position != null && size != null) {
        return position & size;
      }
      return Rect.fromLTWH(0, 0, display.size.width, display.size.height);
    } on Object catch (error) {
      debugPrint('desktop_widget: display lookup failed: $error');
      return const Rect.fromLTWH(0, 0, 1280, 720);
    }
  }

  void _onBoundsChanged(DesktopWidgetBoundsUpdate update) {
    if (update.id != kPrimaryDesktopWidgetId) return;
    final current = _state.primary;
    final next = DesktopWidgetInstance(
      id: update.id,
      x: update.bounds.left,
      y: update.bounds.top,
      width: update.bounds.width,
      height: update.bounds.height,
      alwaysOnTop: current?.alwaysOnTop ?? true,
      visible: _visible,
    );
    _state = _state.upsert(next);
    unawaited(writeDesktopWidgetState(_state));
  }

  void _onAlwaysOnTopChanged(String id, bool alwaysOnTop) {
    if (id != kPrimaryDesktopWidgetId) return;
    final current = _state.primary ?? DesktopWidgetInstance.defaults();
    _state = _state.upsert(current.copyWith(alwaysOnTop: alwaysOnTop));
    unawaited(writeDesktopWidgetState(_state));
  }

  void _onClose(String id) {
    if (id != kPrimaryDesktopWidgetId) return;
    _visible = false;
    final current = _state.primary ?? DesktopWidgetInstance.defaults();
    _state = _state.upsert(current.copyWith(visible: false));
    unawaited(writeDesktopWidgetState(_state));
    unawaited(_ref.read(desktopWidgetEnabledProvider.notifier).set(false));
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

  void _onDataChanged() {
    // The widget engine wrote through the domain writers on its own
    // connection. The main engine's reminder reconciler only listens to its
    // own record bus, so converge notifications explicitly.
    final reconciler = _ref.read(reminderReconcilerProvider);
    unawaited(reconciler.reconcileAll());
    _scheduleRefresh();
  }

  void _scheduleRefresh() {
    if (_disposed || !_supported) return;
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_disposed || !_visible) return;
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
      if (_visible) {
        _visible = false;
        unawaited(host.hide());
      }
    }
  }
}
