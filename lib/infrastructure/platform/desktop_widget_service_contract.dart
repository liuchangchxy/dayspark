import 'package:flutter/widgets.dart' show Rect, VoidCallback;

/// Geometry update reported by the native floating widget window (logical
/// pixels).
class DesktopWidgetBoundsUpdate {
  const DesktopWidgetBoundsUpdate({
    required this.id,
    required this.bounds,
  });

  final String id;
  final Rect bounds;
}

/// Callbacks the native host invokes on the main engine.
class DesktopWidgetHostCallbacks {
  const DesktopWidgetHostCallbacks({
    this.onBoundsChanged,
    this.onAlwaysOnTopChanged,
    this.onClose,
    this.onOpenMain,
    this.onOpacityChanged,
    this.onDataChanged,
  });

  final void Function(DesktopWidgetBoundsUpdate update)? onBoundsChanged;
  final void Function(String id, bool alwaysOnTop)? onAlwaysOnTopChanged;
  final void Function(String id)? onClose;
  final void Function(String location)? onOpenMain;
  final void Function(String id, int opacityPercent, bool persist)?
  onOpacityChanged;
  final VoidCallback? onDataChanged;
}

/// Main-engine side of the Windows desktop floating widget (桌面悬浮窗).
///
/// The native runner owns the frameless window and a second Flutter engine;
/// this service only asks it to show/hide the window and forwards state. Every
/// platform call is guarded by [isSupported] and failures are logged.
abstract interface class DesktopWidgetHostService {
  bool get isSupported;

  void setCallbacks(DesktopWidgetHostCallbacks? callbacks);

  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  });

  /// Hides one floating window when [id] is given (P3-1 multi-instance), or
  /// every floating window when it is omitted.
  Future<void> hide({String? id});

  Future<bool> isVisible();

  Future<void> setLocked(bool locked);

  /// Applies [opacityPercent] (25..100) to every visible floating window.
  Future<void> setOpacity(int opacityPercent);

  Future<void> refresh();

  Future<void> dispose();
}

class NoopDesktopWidgetHostService implements DesktopWidgetHostService {
  const NoopDesktopWidgetHostService();

  @override
  bool get isSupported => false;

  @override
  void setCallbacks(DesktopWidgetHostCallbacks? callbacks) {}

  @override
  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  }) async {}

  @override
  Future<void> hide({String? id}) async {}

  @override
  Future<bool> isVisible() async => false;

  @override
  Future<void> setLocked(bool locked) async {}

  @override
  Future<void> setOpacity(int opacityPercent) async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> dispose() async {}
}
