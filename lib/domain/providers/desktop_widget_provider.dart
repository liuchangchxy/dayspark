import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Rect, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/core/utils/platform_target.dart';

/// Whether the Windows desktop floating widget (桌面悬浮窗) is enabled.
/// Device-local: never synced with an account.
const String kDesktopWidgetEnabledPrefKey = 'desktop_widget_enabled';

/// Persisted geometry and pin state of every widget window, keyed by instance
/// id. The model already holds a list so a future multi-instance widget (P3-1)
/// only needs to create more ids; today the product shows one (`primary`).
const String kDesktopWidgetStatePrefKey = 'desktop_widget_state';

const String kPrimaryDesktopWidgetId = 'primary';

const Size kDesktopWidgetDefaultSize = Size(320, 420);
const Size kDesktopWidgetMinSize = Size(260, 200);
const Size kDesktopWidgetMaxSize = Size(720, 960);

/// One floating widget window's remembered state. Geometry is in logical
/// (96-DPI) pixels so it survives display scaling changes.
@immutable
class DesktopWidgetInstance {
  const DesktopWidgetInstance({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.alwaysOnTop = true,
    this.visible = true,
  });

  factory DesktopWidgetInstance.defaults({String id = kPrimaryDesktopWidgetId}) {
    return DesktopWidgetInstance(
      id: id,
      x: 0,
      y: 0,
      width: kDesktopWidgetDefaultSize.width,
      height: kDesktopWidgetDefaultSize.height,
    );
  }

  final String id;
  final double x;
  final double y;
  final double width;
  final double height;
  final bool alwaysOnTop;
  final bool visible;

  Rect get bounds => Rect.fromLTWH(x, y, width, height);

  DesktopWidgetInstance copyWith({
    double? x,
    double? y,
    double? width,
    double? height,
    bool? alwaysOnTop,
    bool? visible,
  }) {
    return DesktopWidgetInstance(
      id: id,
      x: x ?? this.x,
      y: y ?? this.y,
      width: width ?? this.width,
      height: height ?? this.height,
      alwaysOnTop: alwaysOnTop ?? this.alwaysOnTop,
      visible: visible ?? this.visible,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'alwaysOnTop': alwaysOnTop,
    'visible': visible,
  };

  static DesktopWidgetInstance? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final x = _finite(raw['x']);
    final y = _finite(raw['y']);
    final width = _finite(raw['width']);
    final height = _finite(raw['height']);
    if (id is! String || id.isEmpty) return null;
    if (x == null || y == null || width == null || height == null) return null;
    if (width <= 0 || height <= 0) return null;
    return DesktopWidgetInstance(
      id: id,
      x: x,
      y: y,
      width: width,
      height: height,
      alwaysOnTop: raw['alwaysOnTop'] is bool
          ? raw['alwaysOnTop'] as bool
          : true,
      visible: raw['visible'] is bool ? raw['visible'] as bool : true,
    );
  }

  static double? _finite(Object? value) {
    if (value is num && value.isFinite) return value.toDouble();
    return null;
  }
}

/// The persisted set of widget instances. Corrupt or partially written JSON
/// falls back to an empty list so the caller can supply defaults.
@immutable
class DesktopWidgetState {
  const DesktopWidgetState({this.instances = const []});

  static const DesktopWidgetState empty = DesktopWidgetState();

  final List<DesktopWidgetInstance> instances;

  DesktopWidgetInstance? byId(String id) {
    for (final instance in instances) {
      if (instance.id == id) return instance;
    }
    return null;
  }

  DesktopWidgetInstance? get primary => byId(kPrimaryDesktopWidgetId);

  /// Replaces the instance with the same id, or appends a new one.
  DesktopWidgetState upsert(DesktopWidgetInstance instance) {
    final next = <DesktopWidgetInstance>[];
    var replaced = false;
    for (final existing in instances) {
      if (existing.id == instance.id) {
        next.add(instance);
        replaced = true;
      } else {
        next.add(existing);
      }
    }
    if (!replaced) next.add(instance);
    return DesktopWidgetState(instances: List.unmodifiable(next));
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'instances': [for (final instance in instances) instance.toJson()],
  };

  String encode() => jsonEncode(toJson());

  static DesktopWidgetState decode(String? raw) {
    if (raw == null || raw.isEmpty) return empty;
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return empty;
      final list = json['instances'];
      if (list is! List) return empty;
      final parsed = <DesktopWidgetInstance>[];
      final seen = <String>{};
      for (final item in list) {
        final instance = DesktopWidgetInstance.fromJson(item);
        if (instance == null || !seen.add(instance.id)) continue;
        parsed.add(instance);
      }
      return DesktopWidgetState(instances: List.unmodifiable(parsed));
    } on FormatException {
      return empty;
    }
  }
}

/// Clamps [desired] into [workArea] and the widget's allowed size range.
///
/// The whole window stays reachable: a saved position on a disconnected
/// monitor snaps back into the primary display's work area, and a window
/// larger than the work area anchors at its top-left corner.
Rect clampDesktopWidgetBounds(
  Rect desired,
  Rect workArea, {
  Size minSize = kDesktopWidgetMinSize,
  Size maxSize = kDesktopWidgetMaxSize,
}) {
  final maxWidth = workArea.width < minSize.width
      ? workArea.width
      : workArea.width < maxSize.width
      ? workArea.width
      : maxSize.width;
  final maxHeight = workArea.height < minSize.height
      ? workArea.height
      : workArea.height < maxSize.height
      ? workArea.height
      : maxSize.height;
  final minW = minSize.width > maxWidth ? maxWidth : minSize.width;
  final minH = minSize.height > maxHeight ? maxHeight : minSize.height;
  final width = desired.width.clamp(minW, maxWidth).toDouble();
  final height = desired.height.clamp(minH, maxHeight).toDouble();
  final maxX = workArea.right - width;
  final maxY = workArea.bottom - height;
  final x = maxX < workArea.left
      ? workArea.left
      : desired.left.clamp(workArea.left, maxX).toDouble();
  final y = maxY < workArea.top
      ? workArea.top
      : desired.top.clamp(workArea.top, maxY).toDouble();
  return Rect.fromLTWH(x, y, width, height);
}

/// Bottom-right placement inside [workArea] for a first-run window.
Rect defaultDesktopWidgetBounds(
  Rect workArea, {
  Size size = kDesktopWidgetDefaultSize,
  double margin = 16,
}) {
  final desired = Rect.fromLTWH(
    workArea.right - size.width - margin,
    workArea.bottom - size.height - margin,
    size.width,
    size.height,
  );
  return clampDesktopWidgetBounds(desired, workArea);
}

/// Resolves the remembered window bounds for [id], restoring the last saved
/// geometry (clamped to [workArea]) or falling back to the bottom-right
/// default when nothing usable was stored.
Rect restoreDesktopWidgetBounds(
  DesktopWidgetState state,
  Rect workArea, {
  String id = kPrimaryDesktopWidgetId,
}) {
  final saved = state.byId(id);
  if (saved == null) return defaultDesktopWidgetBounds(workArea);
  return clampDesktopWidgetBounds(saved.bounds, workArea);
}

/// True only on the Windows desktop shell where the native floating window
/// exists. Injected so tests and non-Windows builds never depend on the host
/// platform.
final desktopWidgetSupportedProvider = Provider<bool>((ref) => isWindows);

/// Reads the persisted widget state. SharedPreferences is only written by the
/// main engine (single writer); the floating window engine reads geometry over
/// the method channel instead.
Future<DesktopWidgetState> readDesktopWidgetState() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return DesktopWidgetState.decode(prefs.getString(kDesktopWidgetStatePrefKey));
  } on Object catch (error) {
    debugPrint('desktop_widget: read state failed: $error');
    return DesktopWidgetState.empty;
  }
}

Future<void> writeDesktopWidgetState(DesktopWidgetState state) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kDesktopWidgetStatePrefKey, state.encode());
  } on Object catch (error) {
    debugPrint('desktop_widget: write state failed: $error');
  }
}

/// Persisted on/off switch. The notifier loads lazily from SharedPreferences
/// and writes through on every change so a restart restores the choice.
class DesktopWidgetEnabledNotifier extends Notifier<bool> {
  @override
  bool build() {
    Future.microtask(_load);
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getBool(kDesktopWidgetEnabledPrefKey);
      if (stored != null && stored != state) state = stored;
    } on Object catch (error) {
      debugPrint('desktop_widget: load enabled failed: $error');
    }
  }

  Future<void> set(bool value) async {
    if (state == value) return;
    state = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kDesktopWidgetEnabledPrefKey, value);
    } on Object catch (error) {
      debugPrint('desktop_widget: save enabled failed: $error');
    }
  }
}

final desktopWidgetEnabledProvider =
    NotifierProvider<DesktopWidgetEnabledNotifier, bool>(
      DesktopWidgetEnabledNotifier.new,
    );
