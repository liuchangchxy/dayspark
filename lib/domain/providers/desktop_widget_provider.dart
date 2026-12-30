import 'dart:async' show unawaited;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Rect, Size;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/core/utils/platform_target.dart';
import 'package:screen_retriever/screen_retriever.dart';

/// Whether the Windows desktop floating widget (桌面悬浮窗) is enabled.
/// Device-local: never synced with an account.
const String kDesktopWidgetEnabledPrefKey = 'desktop_widget_enabled';

/// Persisted geometry and pin state of every widget window, keyed by instance
/// id. The model already holds a list so a future multi-instance widget (P3-1)
/// only needs to create more ids; today the product shows one (`primary`).
const String kDesktopWidgetStatePrefKey = 'desktop_widget_state';

const String kPrimaryDesktopWidgetId = 'primary';

/// Registered instance ids in slot order. Slot 0 is the primary window; each
/// further slot is placed one step to the left on first run.
const List<String> kDesktopWidgetInstanceIds = [
  kPrimaryDesktopWidgetId,
  'secondary-1',
  'secondary-2',
];

/// P3-1: the desktop keeps at most three floating panels (mirrors the
/// benchmark's "up to 3 list widgets").
const int kDesktopWidgetMaxInstances = 3;

const Size kDesktopWidgetDefaultSize = Size(320, 420);
const Size kDesktopWidgetMinSize = Size(260, 200);
const Size kDesktopWidgetMaxSize = Size(720, 960);

/// Window opacity bounds for the Windows floating panel. 25% keeps the note
/// legible while letting the desktop show through; 100% is fully opaque.
const int kDesktopWidgetMinOpacityPercent = 25;
const int kDesktopWidgetMaxOpacityPercent = 100;
const int kDesktopWidgetDefaultOpacityPercent = 100;
const String kDesktopWidgetOpacityPrefKey = 'desktop_widget_opacity';

/// Normalizes a persisted or user-selected opacity percentage to the safe
/// 25..100 range. Missing, non-integer and out-of-range values fall back to
/// [fallback] (also normalized), so a corrupt preference never makes a panel
/// invisible or crashes the settings UI.
int normalizeDesktopWidgetOpacity(
  Object? raw, {
  int fallback = kDesktopWidgetDefaultOpacityPercent,
}) {
  final safeFallback =
      fallback.clamp(kDesktopWidgetMinOpacityPercent,
          kDesktopWidgetMaxOpacityPercent);
  if (raw is! int || raw.isNaN) return safeFallback;
  return raw.clamp(kDesktopWidgetMinOpacityPercent,
      kDesktopWidgetMaxOpacityPercent);
}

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

  factory DesktopWidgetInstance.defaults({
    String id = kPrimaryDesktopWidgetId,
  }) {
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

  /// Instances the user wants on screen (`visible` flag on).
  List<DesktopWidgetInstance> get visibleInstances => [
    for (final instance in instances)
      if (instance.visible) instance,
  ];

  /// True while every slot in [kDesktopWidgetInstanceIds] is already taken.
  bool get isAtCapacity => instances.length >= kDesktopWidgetMaxInstances;

  /// First registered instance id not present in [instances], or null when
  /// every slot is taken.
  String? nextInstanceId() {
    if (isAtCapacity) return null;
    for (final id in kDesktopWidgetInstanceIds) {
      if (byId(id) == null) return id;
    }
    return null;
  }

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

  /// Drops the instance with [id]; returns the same state when absent.
  DesktopWidgetState remove(String id) {
    if (byId(id) == null) return this;
    return DesktopWidgetState(
      instances: List.unmodifiable([
        for (final instance in instances)
          if (instance.id != id) instance,
      ]),
    );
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

/// Placement slot of [id] inside [kDesktopWidgetInstanceIds]; unknown ids use
/// slot 0 so they still get the plain bottom-right default.
int desktopWidgetSlotFor(String id) {
  final index = kDesktopWidgetInstanceIds.indexOf(id);
  return index < 0 ? 0 : index;
}

/// Bottom-right placement inside [workArea] for a first-run window.
Rect defaultDesktopWidgetBounds(
  Rect workArea, {
  Size size = kDesktopWidgetDefaultSize,
  double margin = 16,
}) {
  return defaultDesktopWidgetBoundsForSlot(
    workArea,
    0,
    size: size,
    margin: margin,
  );
}

/// Bottom-right placement inside [workArea] for instance slot [slot]. Slot 0
/// is the plain bottom-right default; each further slot steps left by one
/// window width plus [margin] so added panels do not sit exactly on top of
/// each other. [clampDesktopWidgetBounds] keeps every slot reachable on small
/// work areas.
Rect defaultDesktopWidgetBoundsForSlot(
  Rect workArea,
  int slot, {
  Size size = kDesktopWidgetDefaultSize,
  double margin = 16,
}) {
  final step = size.width + margin;
  final desired = Rect.fromLTWH(
    workArea.right - size.width - margin - slot * step,
    workArea.bottom - size.height - margin,
    size.width,
    size.height,
  );
  return clampDesktopWidgetBounds(desired, workArea);
}

/// Resolves the remembered window bounds for [id], restoring the last saved
/// geometry (clamped to [workArea]) or falling back to the slot's default
/// placement when nothing usable was stored.
Rect restoreDesktopWidgetBounds(
  DesktopWidgetState state,
  Rect workArea, {
  String id = kPrimaryDesktopWidgetId,
}) {
  final saved = state.byId(id);
  if (saved == null) {
    return defaultDesktopWidgetBoundsForSlot(
      workArea,
      desktopWidgetSlotFor(id),
    );
  }
  return clampDesktopWidgetBounds(saved.bounds, workArea);
}

/// True only on the Windows desktop shell where the native floating window
/// exists. Injected so tests and non-Windows builds never depend on the host
/// platform.
final desktopWidgetSupportedProvider = Provider<bool>((ref) => isWindows);

/// Resolves the primary display's work area (logical pixels) used to place
/// the floating panels. The real app asks `screen_retriever`; tests override
/// it with a fixed rect so placement never depends on the test host display.
final desktopWidgetWorkAreaProvider = Provider<Future<Rect> Function()>((ref) {
  return () async {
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
  };
});

/// Reads the persisted widget state. SharedPreferences is only written by the
/// main engine (single writer); the floating window engine reads geometry over
/// the method channel instead.
Future<DesktopWidgetState> readDesktopWidgetState() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    return DesktopWidgetState.decode(
      prefs.getString(kDesktopWidgetStatePrefKey),
    );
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

/// The live instance list (geometry, pin, visible). The runtime writes it
/// after native bounds / pin / close reports and after list edits; the
/// Settings entry watches it for the instance rows. Every change is written
/// through to `desktop_widget_state`, so a restart restores each window.
class DesktopWidgetStateNotifier extends Notifier<DesktopWidgetState> {
  bool _loaded = false;
  Future<DesktopWidgetState>? _loading;

  @override
  DesktopWidgetState build() {
    Future.microtask(loaded);
    return DesktopWidgetState.empty;
  }

  /// Synchronous view of the list for callbacks that arrive between
  /// notifications.
  DesktopWidgetState get current => state;

  bool get isLoaded => _loaded;

  /// Loads the persisted list once and returns the current state. Repeated
  /// callers share the same future.
  Future<DesktopWidgetState> loaded() {
    if (_loaded) return Future.value(state);
    return _loading ??= _load();
  }

  Future<DesktopWidgetState> _load() async {
    final restored = await readDesktopWidgetState();
    if (!_loaded) {
      _loaded = true;
      state = restored;
      ref.read(desktopWidgetLoadedProvider.notifier).markLoaded();
    }
    return state;
  }

  /// Replaces the list and persists it. No-op when the encoded value is
  /// unchanged so a no-op sync never rewrites SharedPreferences.
  Future<void> replace(DesktopWidgetState next) async {
    _loaded = true;
    _loading = null;
    if (next.encode() == state.encode()) return;
    state = next;
    await writeDesktopWidgetState(next);
  }

  Future<void> upsert(DesktopWidgetInstance instance) =>
      replace(state.upsert(instance));

  Future<void> remove(String id) => replace(state.remove(id));
}

final desktopWidgetStateProvider =
    NotifierProvider<DesktopWidgetStateNotifier, DesktopWidgetState>(
      DesktopWidgetStateNotifier.new,
    );

/// True once the persisted instance list has been read. Settings watches it
/// so the instance rows appear as soon as the list is known.
class DesktopWidgetLoadedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void markLoaded() {
    if (!state) state = true;
  }
}

final desktopWidgetLoadedProvider =
    NotifierProvider<DesktopWidgetLoadedNotifier, bool>(
      DesktopWidgetLoadedNotifier.new,
    );

/// Device-local floating window opacity percentage (25..100), shared by every
/// panel. Writes go through the single setter so the persisted preference and
/// the native windows always agree; persisted independently of
/// `desktop_widget_state` so older saved JSON stays valid.
class DesktopWidgetOpacityNotifier extends Notifier<int> {
  bool _loaded = false;
  bool _dirtyBeforeLoad = false;
  bool _disposed = false;
  int? _persisted;
  int _persistVersion = 0;
  Future<void>? _loading;

  @override
  int build() {
    ref.onDispose(() => _disposed = true);
    Future.microtask(loaded);
    return kDesktopWidgetDefaultOpacityPercent;
  }

  /// Monotonic generation incremented on every committed persist request.
  int get persistVersion => _persistVersion;

  /// Reserves a persist slot synchronously so a queued write can detect
  /// whether a newer commit superseded it before executing.
  int reservePersist() => ++_persistVersion;

  /// Completes once the persisted opacity has been read. Settings and the
  /// runtime await this so a restart never briefly applies 100% over a
  /// remembered lower value.
  Future<void> loaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(kDesktopWidgetOpacityPrefKey);
      final stored = normalizeDesktopWidgetOpacity(raw);
      _persisted = raw;
      if (!_loaded) {
        _loaded = true;
        if (!_dirtyBeforeLoad && !_disposed && stored != state) state = stored;
      }
    } on Object catch (error) {
      _loaded = true;
      debugPrint('desktop_widget: load opacity failed: $error');
    }
  }

  /// Updates the live opacity value without writing SharedPreferences.
  /// Used during continuous slider drags so every frame previews immediately
  /// without amplifying full-file writes on Windows.
  void preview(int percent) {
    final next = normalizeDesktopWidgetOpacity(percent);
    _dirtyBeforeLoad = true;
    if (state != next) state = next;
  }

  /// Persists [percent] only if [version] is still the latest committed write.
  /// Never modifies live [state], so a queued write cannot revert a newer
  /// preview or trigger rebuilds during widget disposal.
  Future<void> persistIfLatest(int percent, int version) async {
    if (_disposed) return;
    _dirtyBeforeLoad = true;
    final next = normalizeDesktopWidgetOpacity(percent);
    await loaded();
    if (_disposed || version != _persistVersion || _persisted == next) return;
    _persisted = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || version != _persistVersion) return;
      await prefs.setInt(kDesktopWidgetOpacityPrefKey, next);
    } on Object catch (error) {
      if (_persisted == next && version == _persistVersion) _persisted = null;
      debugPrint('desktop_widget: save opacity failed: $error');
    }
  }

  /// Commits a preview value on widget disposal if neither a newer persist
  /// nor a different live value replaced it while dragging.
  void commitPreviewIfUnchanged(int percent, int expectedPersistVersion) {
    if (_disposed) return;
    final next = normalizeDesktopWidgetOpacity(percent);
    if (expectedPersistVersion != _persistVersion || state != next) return;
    final version = reservePersist();
    unawaited(persistIfLatest(next, version));
  }

  /// Applies [percent] and persists it when it differs from the last stored
  /// value. Safe to call after [preview] with the same final value.
  Future<void> set(int percent, {bool persist = true}) async {
    if (!persist) {
      preview(percent);
      return;
    }
    _dirtyBeforeLoad = true;
    final next = normalizeDesktopWidgetOpacity(percent);
    final version = reservePersist();
    if (state != next) state = next;
    await persistIfLatest(next, version);
  }
}

final desktopWidgetOpacityProvider =
    NotifierProvider<DesktopWidgetOpacityNotifier, int>(
      DesktopWidgetOpacityNotifier.new,
    );
