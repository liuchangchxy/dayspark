import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show PhysicalKeyboardKey;
import 'package:flutter/widgets.dart'
    show Offset, Rect, Size, VoidCallback, WidgetsBinding;
import 'package:hotkey_manager/hotkey_manager.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../../../core/utils/platform_target.dart';
import '../../domain/providers/locale_provider.dart' show resolveAppLocale;
import '../../l10n/app_localizations.dart';
import 'capture_window_placement.dart';
import 'desktop_shell_service_contract.dart';

const String _trayIconAsset = 'windows/runner/resources/app_icon.ico';
const String _trayTooltip = 'DaySpark';
const String _windowTitle = 'DaySpark';
// Compact L0 capture window (R12 B3.6): frameless, so the whole 420x180 is
// the capture card. It opens next to the cursor and hides on blur.
const Size _captureWindowSize = Size(420, 180);
const String _captureHotKeyId = 'dayspark.quickCapture';

/// Windows implementation: tray icon, Ctrl+Shift+Space global hotkey, close to
/// tray, and the compact always-on-top L0 capture window. Every platform call
/// is guarded by [isWindows] and failures are logged instead of crashing the
/// UI.
DesktopShellService createDesktopShellService() =>
    WindowsDesktopShellService();

class WindowsDesktopShellService
    with WindowListener, TrayListener
    implements DesktopShellService {
  bool _initialized = false;
  bool _quitting = false;
  VoidCallback? _onCaptureRequested;
  VoidCallback? _onCaptureDismissed;
  VoidCallback? _onAddDesktopWidget;
  Future<void> Function()? _onQuit;
  Future<void> Function()? _onHideToTray;
  HotKey? _captureHotKey;
  bool _captureActive = false;
  bool _captureFocused = false;
  bool _suppressBlur = false;

  @override
  bool get isSupported => isWindows;

  @override
  Future<void> initialize({
    required VoidCallback onCaptureRequested,
    required Future<void> Function() onQuit,
    VoidCallback? onCaptureDismissed,
    VoidCallback? onAddDesktopWidget,
    Future<void> Function()? onHideToTray,
  }) async {
    if (!isWindows || _initialized) return;
    _initialized = true;
    _onCaptureRequested = onCaptureRequested;
    _onCaptureDismissed = onCaptureDismissed;
    _onAddDesktopWidget = onAddDesktopWidget;
    _onQuit = onQuit;
    _onHideToTray = onHideToTray;
    try {
      await windowManager.ensureInitialized();
      // Creates the ITaskbarList3 used by setSkipTaskbar; without this the
      // first setSkipTaskbar call dereferences a null taskbar and crashes.
      await windowManager.waitUntilReadyToShow();
      windowManager.addListener(this);
      // Closing the main window hides it to the tray instead of exiting.
      await windowManager.setPreventClose(true);
      await windowManager.setTitle(_windowTitle);
    } catch (error) {
      debugPrint('desktop shell: window initialization failed: $error');
    }
    await refreshTrayLocale();
    await _registerCaptureHotKey();
  }

  /// Rebuilds the tray context menu for the current in-app locale. Called at
  /// initialization and whenever the user switches language in Settings, so
  /// the native menu does not stay stuck on the startup language.
  Future<void> refreshTrayLocale({Locale? locale}) async {
    if (!isWindows || !_initialized) return;
    await _setupTray(locale: locale);
  }

  Future<void> _setupTray({Locale? locale}) async {
    try {
      trayManager.addListener(this);
      await trayManager.setIcon(_trayIconAsset);
      await trayManager.setToolTip(_trayTooltip);
      final l10n = await _trayStrings(locale: locale);
      final menu = Menu(
        items: [
          MenuItem(
            key: 'show_window',
            label: l10n.trayShowWindow,
            onClick: (_) => unawaited(showMainWindow()),
          ),
          MenuItem(
            key: 'quick_capture',
            label: l10n.trayQuickCapture,
            onClick: (_) => _onCaptureRequested?.call(),
          ),
          MenuItem(
            key: 'add_desktop_widget',
            label: l10n.trayAddDesktopWidget,
            disabled: _onAddDesktopWidget == null,
            onClick: (_) => _onAddDesktopWidget?.call(),
          ),
          MenuItem.separator(),
          MenuItem(
            key: 'quit',
            label: l10n.trayQuit,
            onClick: (_) => unawaited(_quit()),
          ),
        ],
      );
      await trayManager.setContextMenu(menu);
    } catch (error) {
      debugPrint('desktop shell: tray initialization failed: $error');
    }
  }

  Future<AppLocalizations> _trayStrings({Locale? locale}) async {
    var resolved = locale ?? WidgetsBinding.instance.platformDispatcher.locale;
    if (locale == null) {
      try {
        resolved = await resolveAppLocale();
      } on Object {
        // SharedPreferences unavailable (fresh profile / tests): use system locale.
      }
    }
    return lookupAppLocalizations(resolved);
  }

  Future<void> _registerCaptureHotKey() async {
    try {
      final hotKey = HotKey(
        identifier: _captureHotKeyId,
        key: PhysicalKeyboardKey.space,
        modifiers: const [HotKeyModifier.control, HotKeyModifier.shift],
        scope: HotKeyScope.system,
      );
      await hotKeyManager.register(
        hotKey,
        keyDownHandler: (_) => _onCaptureRequested?.call(),
      );
      _captureHotKey = hotKey;
    } catch (error) {
      // Another app may already own the combination; the tray entry still
      // reaches L0 capture.
      debugPrint('desktop shell: hotkey registration failed: $error');
    }
  }

  @override
  void onTrayIconMouseDown() {
    if (!isWindows) return;
    unawaited(showMainWindow());
  }

  @override
  void onTrayIconRightMouseDown() {
    if (!isWindows) return;
    // On Windows the plugin only reports the click; it does not open the
    // context menu until asked.
    unawaited(() async {
      try {
        await trayManager.popUpContextMenu();
      } catch (error) {
        debugPrint('desktop shell: tray menu failed: $error');
      }
    }());
  }

  @override
  void onWindowClose() {
    if (!isWindows || _quitting) return;
    unawaited(hideToTray());
  }

  @override
  void onWindowFocus() {
    if (!isWindows || !_captureActive) return;
    _captureFocused = true;
  }

  @override
  void onWindowBlur() {
    if (!isWindows || !_captureActive || _suppressBlur) return;
    // Only a focused compact window that loses focus is a dismissal. A blur
    // during enter/exit or before the window was ever focused is ignored.
    if (!_captureFocused) return;
    _captureActive = false;
    _captureFocused = false;
    _onCaptureDismissed?.call();
  }

  @override
  Future<bool> isMainWindowVisible() async {
    if (!isWindows) return false;
    try {
      return await windowManager.isVisible();
    } catch (error) {
      debugPrint('desktop shell: isVisible failed: $error');
      return false;
    }
  }

  @override
  Future<void> showMainWindow() async {
    if (!isWindows) return;
    try {
      await windowManager.setSkipTaskbar(false);
      await windowManager.show();
      await windowManager.focus();
    } catch (error) {
      debugPrint('desktop shell: show failed: $error');
    }
  }

  @override
  Future<void> hideToTray() async {
    if (!isWindows) return;
    try {
      await windowManager.hide();
      await windowManager.setSkipTaskbar(true);
    } catch (error) {
      debugPrint('desktop shell: hide failed: $error');
    }
    try {
      await _onHideToTray?.call();
    } catch (error) {
      debugPrint('desktop shell: privacy lock on hide failed: $error');
    }
  }

  @override
  Future<DesktopCaptureWindowState> enterCaptureMode() async {
    if (!isWindows) return DesktopCaptureWindowState.empty;
    try {
      final maximized = await windowManager.isMaximized();
      // Capture the restored (non-maximized) bounds so unmaximizing after the
      // compact window returns to the original size instead of the compact
      // window size.
      if (maximized) await windowManager.unmaximize();
      final previous = DesktopCaptureWindowState(
        bounds: await windowManager.getBounds(),
        visible: await windowManager.isVisible(),
        alwaysOnTop: await windowManager.isAlwaysOnTop(),
        skipTaskbar: await windowManager.isSkipTaskbar(),
        maximized: maximized,
      );
      _suppressBlur = true;
      _captureFocused = false;
      try {
        // Frameless gives the capture card the full 420x180; pinning min and
        // max size keeps the window from being resized while still letting
        // Windows hit-test the Flutter view.
        await windowManager.setAsFrameless();
        await windowManager.setMinimumSize(_captureWindowSize);
        await windowManager.setMaximumSize(_captureWindowSize);
        final target = await _captureWindowBounds();
        if (target != null) {
          await windowManager.setBounds(target);
        } else {
          await windowManager.setSize(_captureWindowSize);
          await windowManager.center();
        }
        await windowManager.setAlwaysOnTop(true);
        await windowManager.setSkipTaskbar(true);
        // Mark active before showing so the focus event that follows the
        // first activation is not dropped.
        _captureActive = true;
        await windowManager.show();
        await windowManager.focus();
      } finally {
        _suppressBlur = false;
      }
      return previous;
    } catch (error) {
      _captureActive = false;
      _captureFocused = false;
      debugPrint('desktop shell: enter capture mode failed: $error');
      return DesktopCaptureWindowState.empty;
    }
  }

  /// Window bounds beside the cursor, clamped to the cursor display's work
  /// area. Returns null when screen information is unavailable.
  Future<Rect?> _captureWindowBounds() async {
    try {
      final cursor = await screenRetriever.getCursorScreenPoint();
      final displays = await screenRetriever.getAllDisplays();
      final areas = <Rect>[];
      for (final display in displays) {
        final position = display.visiblePosition;
        final size = display.visibleSize;
        if (position != null && size != null) {
          areas.add(position & size);
        } else {
          areas.add(Offset.zero & display.size);
        }
      }
      final area = captureWorkAreaFor(cursor, areas);
      if (area == null) return null;
      return placeCaptureWindow(
        cursor: cursor,
        windowSize: _captureWindowSize,
        workArea: area,
      );
    } catch (error) {
      debugPrint('desktop shell: cursor placement failed: $error');
      return null;
    }
  }

  @override
  Future<void> exitCaptureMode(
    DesktopCaptureWindowState previous, {
    bool restoreFocus = true,
  }) async {
    if (!isWindows) return;
    _captureActive = false;
    _captureFocused = false;
    _suppressBlur = true;
    try {
      await windowManager.setTitleBarStyle(TitleBarStyle.normal);
      await windowManager.setMinimumSize(Size.zero);
      await windowManager.setMaximumSize(const Size(100000, 100000));
      await windowManager.setBounds(previous.bounds);
      await windowManager.setAlwaysOnTop(previous.alwaysOnTop);
      if (previous.maximized) await windowManager.maximize();
      if (!previous.visible) {
        await windowManager.hide();
        await windowManager.setSkipTaskbar(true);
        return;
      }
      await windowManager.setSkipTaskbar(previous.skipTaskbar);
      await windowManager.show();
      if (restoreFocus) await windowManager.focus();
    } catch (error) {
      debugPrint('desktop shell: exit capture mode failed: $error');
    } finally {
      _suppressBlur = false;
    }
  }

  @override
  Future<void> beginCaptureDrag() async {
    if (!isWindows) return;
    try {
      await windowManager.startDragging();
    } catch (error) {
      debugPrint('desktop shell: capture drag failed: $error');
    }
  }

  Future<void> _quit() async {
    if (_quitting) return;
    _quitting = true;
    if (isWindows) {
      try {
        await windowManager.setPreventClose(false);
      } catch (error) {
        debugPrint('desktop shell: setPreventClose failed: $error');
      }
    }
    try {
      await _onQuit?.call();
    } catch (error) {
      debugPrint('desktop shell: quit cleanup failed: $error');
    }
    await dispose();
  }

  @override
  Future<void> dispose() async {
    if (!isWindows || !_initialized) return;
    _initialized = false;
    try {
      await windowManager.setPreventClose(false);
    } catch (error) {
      debugPrint('desktop shell: setPreventClose failed: $error');
    }
    final hotKey = _captureHotKey;
    _captureHotKey = null;
    if (hotKey != null) {
      try {
        await hotKeyManager.unregister(hotKey);
      } catch (error) {
        debugPrint('desktop shell: hotkey cleanup failed: $error');
      }
    }
    try {
      trayManager.removeListener(this);
    } catch (error) {
      debugPrint('desktop shell: tray listener cleanup failed: $error');
    }
    try {
      windowManager.removeListener(this);
    } catch (error) {
      debugPrint('desktop shell: window listener cleanup failed: $error');
    }
    try {
      await trayManager.destroy();
    } catch (error) {
      debugPrint('desktop shell: tray destroy failed: $error');
    }
    try {
      await windowManager.destroy();
    } catch (error) {
      debugPrint('desktop shell: window destroy failed: $error');
    }
  }
}
