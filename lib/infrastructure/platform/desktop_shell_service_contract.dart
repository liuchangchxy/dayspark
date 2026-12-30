import 'package:flutter/widgets.dart' show Rect, VoidCallback;

/// The main window state captured before the compact L0 window takes over.
class DesktopCaptureWindowState {
  const DesktopCaptureWindowState({
    required this.bounds,
    required this.visible,
    required this.alwaysOnTop,
    required this.skipTaskbar,
    this.maximized = false,
  });

  static const DesktopCaptureWindowState empty = DesktopCaptureWindowState(
    bounds: Rect.zero,
    visible: true,
    alwaysOnTop: false,
    skipTaskbar: false,
  );

  final Rect bounds;
  final bool visible;
  final bool alwaysOnTop;
  final bool skipTaskbar;
  final bool maximized;

  DesktopCaptureWindowState copyWith({bool? visible}) {
    return DesktopCaptureWindowState(
      bounds: bounds,
      visible: visible ?? this.visible,
      alwaysOnTop: alwaysOnTop,
      skipTaskbar: skipTaskbar,
      maximized: maximized,
    );
  }
}

/// Desktop integration the Windows shell owns: tray, global hotkey, close to
/// tray and the compact L0 capture window. Non-Windows implementations are
/// safe no-ops.
abstract interface class DesktopShellService {
  bool get isSupported;

  /// [onCaptureDismissed] fires when the compact L0 window loses focus; the
  /// capture surface treats it like Esc (cancel the capture and restore the
  /// main window). [onAddDesktopWidget] is the tray's "Add desktop widget"
  /// item (P3-1); it adds one floating panel and turns the widget on.
  /// [onHideToTray] fires when the main window is hidden to the tray so the
  /// privacy lock can re-lock before the window is shown again.
  Future<void> initialize({
    required VoidCallback onCaptureRequested,
    required Future<void> Function() onQuit,
    VoidCallback? onCaptureDismissed,
    VoidCallback? onAddDesktopWidget,
    Future<void> Function()? onHideToTray,
  });

  Future<bool> isMainWindowVisible();

  Future<void> showMainWindow();

  Future<void> hideToTray();

  Future<DesktopCaptureWindowState> enterCaptureMode();

  /// Restores the main window after compact L0 capture. [restoreFocus] is
  /// false when the compact window only lost focus, so the app the user
  /// switched to keeps the keyboard focus.
  Future<void> exitCaptureMode(
    DesktopCaptureWindowState previous, {
    bool restoreFocus = true,
  });

  /// Starts a native drag of the compact L0 window (frameless window).
  Future<void> beginCaptureDrag();

  Future<void> dispose();
}

class NoopDesktopShellService implements DesktopShellService {
  const NoopDesktopShellService();

  @override
  bool get isSupported => false;

  @override
  Future<void> initialize({
    required VoidCallback onCaptureRequested,
    required Future<void> Function() onQuit,
    VoidCallback? onCaptureDismissed,
    VoidCallback? onAddDesktopWidget,
    Future<void> Function()? onHideToTray,
  }) async {}

  @override
  Future<bool> isMainWindowVisible() async => false;

  @override
  Future<void> showMainWindow() async {}

  @override
  Future<void> hideToTray() async {}

  @override
  Future<DesktopCaptureWindowState> enterCaptureMode() async =>
      DesktopCaptureWindowState.empty;

  @override
  Future<void> exitCaptureMode(
    DesktopCaptureWindowState previous, {
    bool restoreFocus = true,
  }) async {}

  @override
  Future<void> beginCaptureDrag() async {}

  @override
  Future<void> dispose() async {}
}
