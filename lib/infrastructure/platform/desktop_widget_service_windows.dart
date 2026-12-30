import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, PlatformException;
import 'package:flutter/widgets.dart' show Rect;

import '../../../core/utils/platform_target.dart';
import 'desktop_widget_service_contract.dart';

const MethodChannel desktopWidgetHostChannel = MethodChannel(
  'com.dayspark.app/desktop_widget_host',
);

/// Windows implementation of [DesktopWidgetHostService]. It talks to the
/// runner's `DesktopWidgetManager` (windows/runner/desktop_widget_window.cpp),
/// which owns the frameless floating window and its second Flutter engine.
DesktopWidgetHostService createDesktopWidgetHostService() =>
    WindowsDesktopWidgetHostService();

class WindowsDesktopWidgetHostService implements DesktopWidgetHostService {
  @override
  bool get isSupported => isWindows;

  @override
  void setCallbacks(DesktopWidgetHostCallbacks? callbacks) {
    if (!isWindows) return;
    if (callbacks == null) {
      desktopWidgetHostChannel.setMethodCallHandler(null);
      return;
    }
    desktopWidgetHostChannel.setMethodCallHandler((call) async {
      final args = call.arguments;
      final map = args is Map ? args : const <Object?, Object?>{};
      switch (call.method) {
        case 'onBoundsChanged':
          final id = map['id'];
          final x = _double(map['x']);
          final y = _double(map['y']);
          final width = _double(map['width']);
          final height = _double(map['height']);
          if (id is String &&
              x != null &&
              y != null &&
              width != null &&
              height != null) {
            callbacks.onBoundsChanged?.call(
              DesktopWidgetBoundsUpdate(
                id: id,
                bounds: Rect.fromLTWH(x, y, width, height),
              ),
            );
          }
        case 'onAlwaysOnTopChanged':
          final id = map['id'];
          final value = map['value'];
          if (id is String && value is bool) {
            callbacks.onAlwaysOnTopChanged?.call(id, value);
          }
        case 'onClose':
          final id = map['id'];
          if (id is String) callbacks.onClose?.call(id);
        case 'onOpenMain':
          final location = map['location'];
          if (location is String) callbacks.onOpenMain?.call(location);
        case 'onOpacityChanged':
          final id = map['id'];
          final opacity = map['opacityPercent'];
          final persist = map['persist'] is bool ? map['persist'] as bool : true;
          if (id is String && opacity is int) {
            callbacks.onOpacityChanged?.call(id, opacity, persist);
          }
        case 'onDataChanged':
          callbacks.onDataChanged?.call();
      }
      return null;
    });
  }

  @override
  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  }) async {
    if (!isWindows) return;
    try {
      await desktopWidgetHostChannel.invokeMethod<void>('show', {
        'id': id,
        'x': bounds.left,
        'y': bounds.top,
        'width': bounds.width,
        'height': bounds.height,
        'alwaysOnTop': alwaysOnTop,
        'locked': locked,
        'opacityPercent': opacityPercent,
      });
    } on MissingPluginException {
      // Runner without the desktop widget bridge (tests / older builds).
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: show failed: $error');
    }
  }

  @override
  Future<void> hide({String? id}) async {
    if (!isWindows) return;
    try {
      await desktopWidgetHostChannel.invokeMethod<void>(
        'hide',
        id == null ? null : {'id': id},
      );
    } on MissingPluginException {
      // Ignored.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: hide failed: $error');
    }
  }

  @override
  Future<bool> isVisible() async {
    if (!isWindows) return false;
    try {
      return await desktopWidgetHostChannel.invokeMethod<bool>('isVisible') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: isVisible failed: $error');
      return false;
    }
  }

  @override
  Future<void> setLocked(bool locked) async {
    if (!isWindows) return;
    try {
      await desktopWidgetHostChannel.invokeMethod<void>('setLocked', {
        'locked': locked,
      });
    } on MissingPluginException {
      // Ignored.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: setLocked failed: $error');
    }
  }

  @override
  Future<void> setOpacity(int opacityPercent) async {
    if (!isWindows) return;
    try {
      await desktopWidgetHostChannel.invokeMethod<void>('setOpacity', {
        'opacityPercent': opacityPercent,
      });
    } on MissingPluginException {
      // Ignored.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: setOpacity failed: $error');
    }
  }

  @override
  Future<void> refresh() async {
    if (!isWindows) return;
    try {
      await desktopWidgetHostChannel.invokeMethod<void>('refresh');
    } on MissingPluginException {
      // Ignored.
    } on PlatformException catch (error) {
      debugPrint('desktop_widget: refresh failed: $error');
    }
  }

  @override
  Future<void> dispose() async {
    if (!isWindows) return;
    setCallbacks(null);
    await hide();
  }

  static double? _double(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return null;
  }
}
