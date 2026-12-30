import 'dart:async';

import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/desktop_widget_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/infrastructure/platform/desktop_widget_service.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_app.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_data.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_entry.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_runtime.dart';
import 'package:dayspark/ui/r9/pages/settings/desktop_widget_settings.dart';
import 'package:flutter/foundation.dart' show ValueKey, ValueNotifier;
import 'package:flutter/material.dart'
    show
        Locale,
        MaterialApp,
        Offset,
        Rect,
        Scaffold,
        Scrollable,
        SingleChildScrollView,
        Size,
        SizedBox,
        Slider,
        ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../helpers/test_database.dart';
import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

/// Records every SharedPreferences write so drag write amplification and
/// single-writer guarantees can be asserted directly.
class _SpyPrefsStore extends SharedPreferencesStorePlatform {
  _SpyPrefsStore(Map<String, Object> initial)
    : _delegate = InMemorySharedPreferencesStore.withData({
        for (final entry in initial.entries)
          entry.key.startsWith('flutter.') ? entry.key : 'flutter.${entry.key}':
              entry.value,
      });

  _SpyPrefsStore.wrapping(this._delegate);

  final SharedPreferencesStorePlatform _delegate;
  final List<({String key, Object value})> writes = [];

  int writesFor(String key) {
    final full = key.startsWith('flutter.') ? key : 'flutter.$key';
    return writes.where((w) => w.key == full).length;
  }

  void clearWrites() => writes.clear();

  @override
  Future<Map<String, Object>> getAll() => _delegate.getAll();

  @override
  Future<bool> remove(String key) => _delegate.remove(key);

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    writes.add((key: key, value: value));
    return _delegate.setValue(valueType, key, value);
  }

  @override
  Future<bool> clear() => _delegate.clear();
}

class _OpacityHost implements DesktopWidgetHostService {
  @override
  bool get isSupported => true;

  DesktopWidgetHostCallbacks? callbacks;
  final List<({String id, int opacityPercent})> shown = [];
  final List<int> opacityCalls = [];
  int refreshCalls = 0;

  @override
  void setCallbacks(DesktopWidgetHostCallbacks? callbacks) {
    this.callbacks = callbacks;
  }

  @override
  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  }) async {
    shown.add((id: id, opacityPercent: opacityPercent));
  }

  @override
  Future<void> hide({String? id}) async {}

  @override
  Future<bool> isVisible() async => shown.isNotEmpty;

  @override
  Future<void> setLocked(bool locked) async {}

  @override
  Future<void> setOpacity(int opacityPercent) async {
    opacityCalls.add(opacityPercent);
  }

  @override
  Future<void> refresh() async {
    refreshCalls++;
  }

  @override
  Future<void> dispose() async {}
}

class _OpacityWidgetController extends ValueNotifier<int>
    implements DesktopWidgetController {
  _OpacityWidgetController({int initialOpacity = 100})
    : _opacityPercent = initialOpacity,
      super(0);

  @override
  bool get alwaysOnTop => true;

  int _opacityPercent;

  @override
  int get opacityPercent => _opacityPercent;

  @override
  int get dataRevision => value;

  int loadSnapshotCalls = 0;
  final List<({int percent, bool persist})> opacityCalls = [];

  void pushHostOpacity(int percent) {
    if (_opacityPercent == percent) return;
    _opacityPercent = percent;
    notifyListeners();
  }

  @override
  Future<DesktopWidgetSnapshot> loadSnapshot() async {
    loadSnapshotCalls++;
    return DesktopWidgetSnapshot(date: DateTime(2026, 12, 31));
  }

  @override
  Future<bool> toggle(DesktopWidgetRow row) async => true;

  @override
  Future<bool> quickAdd(String text) async => true;

  @override
  Future<void> setAlwaysOnTop(bool value) async {}

  @override
  Future<void> setOpacity(int percent, {bool persist = true}) async {
    _opacityPercent = normalizeDesktopWidgetOpacity(
      percent,
      fallback: _opacityPercent,
    );
    opacityCalls.add((percent: _opacityPercent, persist: persist));
    notifyListeners();
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> openMain({String? location}) async {}

  @override
  Future<void> startDrag() async {}

  @override
  Future<void> startResize(DesktopWidgetResizeEdge edge) async {}
}

/// Simulates `windows/runner/desktop_widget_window.cpp` DesktopWidgetManager
/// routing between the main host channel and the floating widget channel.
class _SimulatedNativeBridge {
  _SimulatedNativeBridge({required this.host});

  final _OpacityHost host;
  int opacityPercent = 100;
  final List<({String method, Object? args})> hostToNative = [];
  final List<({String method, Object? args})> nativeToWidget = [];
  final List<({String id, int percent, bool persist})> nativeToHost = [];

  Future<void> invokeWidget(String method, Map<String, Object?> args) async {
    nativeToWidget.add((method: method, args: args));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      desktopWidgetChannel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
  }

  Future<Object?> onWidgetChannelCall(MethodCall call) async {
    final map = call.arguments is Map
        ? call.arguments as Map
        : const <Object?, Object?>{};
    switch (call.method) {
      case 'ready':
      case 'getState':
        return {
          'alwaysOnTop': true,
          'locked': false,
          'opacityPercent': opacityPercent,
        };
      case 'setOpacity':
        final raw = map['opacityPercent'];
        final persist = map['persist'] is bool ? map['persist'] as bool : true;
        final next = normalizeDesktopWidgetOpacity(
          raw is int ? raw : opacityPercent,
          fallback: opacityPercent,
        );
        final changed = next != opacityPercent;
        opacityPercent = next;
        // Mirrors DesktopWidgetManager::ApplyOpacityFromWidget: notify host
        // only on change or persist, never echo back to sender.
        if (changed || persist) {
          nativeToHost.add((id: 'primary', percent: next, persist: persist));
          host.callbacks?.onOpacityChanged?.call('primary', next, persist);
        }
        return null;
      default:
        return null;
    }
  }

  Future<void> onHostSetOpacity(int percent) async {
    hostToNative.add((method: 'setOpacity', args: percent));
    final next = normalizeDesktopWidgetOpacity(percent, fallback: opacityPercent);
    if (next == opacityPercent) return;
    opacityPercent = next;
    // Mirrors DesktopWidgetManager::OnHostCall("setOpacity"): push to widget
    // engines, never echo onOpacityChanged back to main engine.
    await invokeWidget('setOpacity', {'opacityPercent': next});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferencesStorePlatform originalStore;

  setUp(() {
    originalStore = SharedPreferencesStorePlatform.instance;
  });

  tearDown(() {
    SharedPreferencesStorePlatform.instance = originalStore;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(desktopWidgetChannel, null);
  });

  group('desktop widget opacity normalization', () {
    test('clamps to 25..100 and falls back on invalid values', () {
      expect(normalizeDesktopWidgetOpacity(null), 100);
      expect(normalizeDesktopWidgetOpacity('80'), 100);
      expect(normalizeDesktopWidgetOpacity(3.5), 100);
      expect(normalizeDesktopWidgetOpacity(-10), 25);
      expect(normalizeDesktopWidgetOpacity(0), 25);
      expect(normalizeDesktopWidgetOpacity(24), 25);
      expect(normalizeDesktopWidgetOpacity(25), 25);
      expect(normalizeDesktopWidgetOpacity(63), 63);
      expect(normalizeDesktopWidgetOpacity(100), 100);
      expect(normalizeDesktopWidgetOpacity(250), 100);
      expect(normalizeDesktopWidgetOpacity(null, fallback: 1), 25);
      expect(normalizeDesktopWidgetOpacity(null, fallback: 500), 100);
    });
  });

  group('desktop widget runtime opacity persistence', () {
    late _OpacityHost host;
    late _SpyPrefsStore spyStore;
    late ProviderContainer container;
    late DesktopWidgetRuntime runtime;

    Future<void> boot({Map<String, Object> prefs = const {}}) async {
      final initial = <String, Object>{
        'desktop_widget_enabled': true,
        ...prefs,
      };
      spyStore = _SpyPrefsStore(initial);
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _OpacityHost();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(host),
          desktopWidgetWorkAreaProvider.overrideWithValue(
            () async => const Rect.fromLTWH(0, 0, 1920, 1040),
          ),
        ],
      );
      addTearDown(container.dispose);
      runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;
    }

    test('remembered opacity is passed on show and survives restart', () async {
      await boot(prefs: {kDesktopWidgetOpacityPrefKey: 40});
      await runtime.settled;

      expect(host.shown.single.opacityPercent, 40);
      expect(host.opacityCalls, isEmpty);
      expect(container.read(desktopWidgetOpacityProvider), 40);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(kDesktopWidgetOpacityPrefKey);
      expect(raw, 40);
      container.dispose();

      await boot(prefs: {kDesktopWidgetOpacityPrefKey: raw!});
      expect(host.shown.single.opacityPercent, 40);
      expect(host.opacityCalls, isEmpty);
      runtime.dispose();
    });

    test('out-of-range persisted opacity is clamped before reaching native', () async {
      await boot(prefs: {kDesktopWidgetOpacityPrefKey: 5});
      expect(host.shown.single.opacityPercent, 25);
      expect(container.read(desktopWidgetOpacityProvider), 25);
      runtime.dispose();
    });

    test('preview does not write disk; commit persists once without double host call', () async {
      await boot();
      expect(host.shown.single.opacityPercent, 100);
      host.opacityCalls.clear();
      spyStore.clearWrites();

      final notifier = container.read(desktopWidgetOpacityProvider.notifier);
      notifier.preview(80);
      notifier.preview(65);
      notifier.preview(55);
      await runtime.settled;

      expect(container.read(desktopWidgetOpacityProvider), 55);
      expect(host.opacityCalls, [80, 65, 55]);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 0);

      // Final commit at the same value writes once and does not re-send host.
      await runtime.setOpacity(55);
      await runtime.settled;
      expect(host.opacityCalls, [80, 65, 55]);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 55);

      await runtime.setOpacity(1);
      await runtime.settled;
      expect(host.opacityCalls.last, 25);
      expect(host.opacityCalls.where((v) => v == 25), hasLength(1));

      await runtime.setOpacity(300);
      await runtime.settled;
      expect(host.opacityCalls.last, 100);
      expect(host.opacityCalls.where((v) => v == 100), hasLength(1));
      expect(container.read(desktopWidgetOpacityProvider), 100);
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
      runtime.dispose();
    });

    test('native panel callback previews without echo and persists on commit', () async {
      await boot();
      host.opacityCalls.clear();
      spyStore.clearWrites();

      host.callbacks!.onOpacityChanged!('primary', 48, false);
      host.callbacks!.onOpacityChanged!('primary', 35, false);
      await runtime.settled;
      expect(container.read(desktopWidgetOpacityProvider), 35);
      expect(host.opacityCalls, isEmpty);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 0);

      // Commit with the same final value persists once without echoing back.
      host.callbacks!.onOpacityChanged!('primary', 35, true);
      await runtime.settled;
      expect(host.opacityCalls, isEmpty);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 35);

      // Duplicate commit does not rewrite SharedPreferences.
      host.callbacks!.onOpacityChanged!('primary', 35, true);
      await runtime.settled;
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      runtime.dispose();
    });

    test('blocked sync queue: 60 commit then 40 preview keeps live 40 and persists 60', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      spyStore = _SpyPrefsStore({
        'desktop_widget_enabled': false,
        kDesktopWidgetOpacityPrefKey: 80,
      });
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _OpacityHost();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(host),
          desktopWidgetWorkAreaProvider.overrideWithValue(() {
            if (gateArmed) {
              if (!workAreaEntered.isCompleted) workAreaEntered.complete();
              return workAreaGate.future;
            }
            return Future<Rect>.value(const Rect.fromLTWH(0, 0, 1920, 1040));
          }),
        ],
      );
      addTearDown(container.dispose);
      runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;
      spyStore.clearWrites();
      host.opacityCalls.clear();

      // Stall _syncTail inside _syncNow() -> _workArea().
      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      host.callbacks!.onOpacityChanged!('primary', 60, true);
      host.callbacks!.onOpacityChanged!('primary', 40, false);
      expect(container.read(desktopWidgetOpacityProvider), 40);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 0);

      // Release _syncTail: queued persist(60) runs and must not revert live 40.
      gateArmed = false;
      workAreaGate.complete(const Rect.fromLTWH(0, 0, 1920, 1040));
      await runtime.settled;

      expect(container.read(desktopWidgetOpacityProvider), 40);
      expect(host.opacityCalls, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 60);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      runtime.dispose();
    });

    test('blocked sync queue: 60 commit then 40 commit persists only 40', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      spyStore = _SpyPrefsStore({
        'desktop_widget_enabled': false,
        kDesktopWidgetOpacityPrefKey: 80,
      });
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _OpacityHost();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(host),
          desktopWidgetWorkAreaProvider.overrideWithValue(() {
            if (gateArmed) {
              if (!workAreaEntered.isCompleted) workAreaEntered.complete();
              return workAreaGate.future;
            }
            return Future<Rect>.value(const Rect.fromLTWH(0, 0, 1920, 1040));
          }),
        ],
      );
      addTearDown(container.dispose);
      runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;
      spyStore.clearWrites();
      host.opacityCalls.clear();

      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      host.callbacks!.onOpacityChanged!('primary', 60, true);
      host.callbacks!.onOpacityChanged!('primary', 40, true);
      expect(container.read(desktopWidgetOpacityProvider), 40);

      gateArmed = false;
      workAreaGate.complete(const Rect.fromLTWH(0, 0, 1920, 1040));
      await runtime.settled;

      expect(container.read(desktopWidgetOpacityProvider), 40);
      expect(host.opacityCalls, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 40);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      runtime.dispose();
    });

    test('blocked sync queue: 60 commit then local preview 40 keeps live 40 and sends 40', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      spyStore = _SpyPrefsStore({
        'desktop_widget_enabled': false,
        kDesktopWidgetOpacityPrefKey: 80,
      });
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _OpacityHost();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(host),
          desktopWidgetWorkAreaProvider.overrideWithValue(() {
            if (gateArmed) {
              if (!workAreaEntered.isCompleted) workAreaEntered.complete();
              return workAreaGate.future;
            }
            return Future<Rect>.value(const Rect.fromLTWH(0, 0, 1920, 1040));
          }),
        ],
      );
      addTearDown(container.dispose);
      runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;
      spyStore.clearWrites();
      host.opacityCalls.clear();

      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      host.callbacks!.onOpacityChanged!('primary', 60, true);
      container.read(desktopWidgetOpacityProvider.notifier).preview(40);
      expect(container.read(desktopWidgetOpacityProvider), 40);

      gateArmed = false;
      workAreaGate.complete(const Rect.fromLTWH(0, 0, 1920, 1040));
      await runtime.settled;

      expect(container.read(desktopWidgetOpacityProvider), 40);
      expect(host.opacityCalls, [40]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 60);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      runtime.dispose();
    });

    test('blocked sync queue: 60 commit then local set 100 keeps live and disk 100', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      spyStore = _SpyPrefsStore({
        'desktop_widget_enabled': false,
        kDesktopWidgetOpacityPrefKey: 80,
      });
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _OpacityHost();
      container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(host),
          desktopWidgetWorkAreaProvider.overrideWithValue(() {
            if (gateArmed) {
              if (!workAreaEntered.isCompleted) workAreaEntered.complete();
              return workAreaGate.future;
            }
            return Future<Rect>.value(const Rect.fromLTWH(0, 0, 1920, 1040));
          }),
        ],
      );
      addTearDown(container.dispose);
      runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;
      spyStore.clearWrites();
      host.opacityCalls.clear();

      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      host.callbacks!.onOpacityChanged!('primary', 60, true);
      await container.read(desktopWidgetOpacityProvider.notifier).set(100);
      expect(container.read(desktopWidgetOpacityProvider), 100);

      gateArmed = false;
      workAreaGate.complete(const Rect.fromLTWH(0, 0, 1920, 1040));
      await runtime.settled;

      expect(container.read(desktopWidgetOpacityProvider), 100);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      runtime.dispose();
    });
  });

  group('end-to-end single-writer sync across main and widget engines', () {
    test('main saves opacity, widget never overwrites other prefs or startup value', () async {
      final spyStore = _SpyPrefsStore({
        'desktop_widget_enabled': true,
        kDesktopWidgetOpacityPrefKey: 40,
        'other_pref': 'main_latest',
      });
      SharedPreferencesStorePlatform.instance = spyStore;
      SharedPreferences.resetStatic();

      final db = createTestDatabase();
      addTearDown(db.close);
      await db.into(db.calendars).insert(CalendarsCompanion.insert(name: 'Main'));

      final host = _OpacityHost();
      late _SimulatedNativeBridge bridge;
      bridge = _SimulatedNativeBridge(host: host);

      final mainContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
          desktopWidgetSupportedProvider.overrideWithValue(true),
          desktopWidgetHostServiceProvider.overrideWithValue(
            _BridgedHost(host, bridge),
          ),
          desktopWidgetWorkAreaProvider.overrideWithValue(
            () async => const Rect.fromLTWH(0, 0, 1920, 1040),
          ),
        ],
      );
      addTearDown(mainContainer.dispose);
      final runtime = mainContainer.read(desktopWidgetRuntimeProvider);
      await runtime.settled;

      expect(bridge.opacityPercent, 40);

      // Simulate native receiving a newer opacity from main BEFORE the widget
      // engine finishes attaching its MethodCallHandler and invoking `ready`.
      await bridge.onHostSetOpacity(52);
      expect(bridge.nativeToHost, isEmpty);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            desktopWidgetChannel,
            bridge.onWidgetChannelCall,
          );

      final widgetContainer = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      addTearDown(widgetContainer.dispose);
      final widgetController = WidgetEngineController(
        instanceId: 'primary',
        db: db,
        container: widgetContainer,
        readInitialLocked: () async => false,
      );
      addTearDown(widgetController.dispose);
      final initialRevision = widgetController.dataRevision;
      spyStore.clearWrites();

      // Attach widget channel: `ready` supplies authoritative 52%, ignoring
      // stale 40 in SharedPreferences and writing nothing. Lock state transitions
      // from fail-closed (true) to host-reported unlocked (false) once.
      widgetController.attachChannel();
      await pumpEventQueue(times: 5);
      expect(widgetController.opacityPercent, 52);
      expect(widgetController.dataRevision, initialRevision + 1);
      expect(spyStore.writes, isEmpty);

      // `refresh` must not revert opacity back to SharedPreferences value.
      await bridge.invokeWidget('refresh', const {});
      await pumpEventQueue(times: 5);
      expect(widgetController.opacityPercent, 52);
      expect(spyStore.writes, isEmpty);

      // Widget drag previews without disk writes, then commits once via main.
      final revBeforeDrag = widgetController.dataRevision;
      await widgetController.setOpacity(60, persist: false);
      await widgetController.setOpacity(65, persist: false);
      await widgetController.setOpacity(65, persist: false);
      await runtime.settled;
      expect(widgetController.dataRevision, revBeforeDrag);
      expect(mainContainer.read(desktopWidgetOpacityProvider), 65);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 0);
      expect(bridge.nativeToHost, hasLength(2));

      await widgetController.setOpacity(65, persist: true);
      await runtime.settled;
      expect(widgetController.dataRevision, revBeforeDrag);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 65);
      expect(prefs.getString('other_pref'), 'main_latest');

      // Main engine updates opacity -> widget syncs live, zero host echoes,
      // zero widget DB refresh, single pref write, other_pref preserved.
      bridge.nativeToHost.clear();
      spyStore.clearWrites();
      await runtime.setOpacity(30);
      await runtime.settled;
      await pumpEventQueue(times: 5);
      expect(widgetController.opacityPercent, 30);
      expect(widgetController.dataRevision, revBeforeDrag);
      expect(bridge.nativeToHost, isEmpty);
      expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 30);
      expect(prefs.getString('other_pref'), 'main_latest');

      runtime.dispose();
    });
  });

  r9TestWidgets('floating panel uses host opacity, ignores stale prefs, and avoids DB refresh during drag', (tester) async {
    final spyStore = _SpyPrefsStore({
      kDesktopWidgetOpacityPrefKey: 95,
      'other_pref': 'keep_me',
    });
    SharedPreferencesStorePlatform.instance = spyStore;
    SharedPreferences.resetStatic();

    final controller = _OpacityWidgetController(initialOpacity: 70);
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      DesktopWidgetApp(
        controller: controller,
        locale: const Locale('en'),
        themeMode: ThemeMode.light,
      ),
    );
    await tester.pumpAndSettle();
    final snapshotsAfterBoot = controller.loadSnapshotCalls;
    spyStore.clearWrites();

    expect(find.byKey(const ValueKey('desktop-widget:opacity-value')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('desktop-widget:opacity')));
    await tester.pumpAndSettle();
    // Authoritative host value (70), NOT stale SharedPreferences value (95).
    expect(find.text('70%'), findsOneWidget);

    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('desktop-widget:opacity-slider')),
    );
    expect(slider.min, kDesktopWidgetMinOpacityPercent.toDouble());
    expect(slider.max, kDesktopWidgetMaxOpacityPercent.toDouble());
    expect(slider.divisions, 75);

    // Continuous drag emits persist=false frames and one persist=true on end.
    await tester.drag(
      find.byKey(const ValueKey('desktop-widget:opacity-slider')),
      const Offset(-70, 0),
    );
    await tester.pumpAndSettle();
    expect(controller.opacityCalls, isNotEmpty);
    expect(controller.opacityCalls.last.persist, isTrue);
    expect(controller.opacityCalls.last.percent, lessThan(70));
    expect(controller.opacityCalls.last.percent, greaterThanOrEqualTo(25));
    expect(
      controller.opacityCalls.where((c) => !c.persist),
      isNotEmpty,
    );
    // Pure opacity drag must never reload snapshots or write SharedPreferences.
    expect(controller.loadSnapshotCalls, snapshotsAfterBoot);
    expect(spyStore.writes, isEmpty);

    // Live update pushed from the main engine moves the panel slider/label.
    controller.pushHostOpacity(42);
    await tester.pumpAndSettle();
    expect(find.text('42%'), findsOneWidget);
    expect(controller.loadSnapshotCalls, snapshotsAfterBoot);

    await tester.tap(find.byKey(const ValueKey('desktop-widget:opacity-reset')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    expect(controller.opacityCalls.last.percent, 100);
    expect(controller.opacityCalls.last.persist, isTrue);
    expect(spyStore.writes, isEmpty);
  });

  r9TestWidgets('settings opacity row previews without write amplification, clamps, and resets', (tester) async {
    final host = _OpacityHost();
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {
        'desktop_widget_enabled': true,
        kDesktopWidgetOpacityPrefKey: 60,
      },
      initialQuery: const {'open': 'settings', 'section': 'general'},
      overrides: [
        desktopWidgetSupportedProvider.overrideWithValue(true),
        desktopWidgetHostServiceProvider.overrideWithValue(host),
        desktopWidgetWorkAreaProvider.overrideWithValue(
          () async => const Rect.fromLTWH(0, 0, 1920, 1040),
        ),
        notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
      ],
    );
    // Wrap the store installed by pumpR9App so every real write is counted.
    final spyStore = _SpyPrefsStore.wrapping(
      SharedPreferencesStorePlatform.instance,
    );
    SharedPreferencesStorePlatform.instance = spyStore;
    final entry = find.byKey(const ValueKey('settings:desktop-widget'));
    await tester.scrollUntilVisible(entry, 240, scrollable: find.byType(Scrollable).last);
    final container = ProviderScope.containerOf(tester.element(entry));
    container.read(desktopWidgetRuntimeProvider);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pumpAndSettle();

    final value = find.byKey(const ValueKey('settings:desktop-widget:opacity-value'));
    await tester.scrollUntilVisible(value, 240, scrollable: find.byType(Scrollable).last);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    final prefsInitial = await SharedPreferences.getInstance();
    expect(prefsInitial.getInt(kDesktopWidgetOpacityPrefKey), 60);
    expect(container.read(desktopWidgetOpacityProvider), 60);
    expect(find.text('60%'), findsOneWidget);

    // Drag slider continuously: single disk write at drag end.
    spyStore.clearWrites();
    host.opacityCalls.clear();
    await tester.drag(
      find.byKey(const ValueKey('settings:desktop-widget:opacity-slider')),
      const Offset(-80, 0),
    );
    await tester.pumpAndSettle();
    final dragged = container.read(desktopWidgetOpacityProvider);
    expect(dragged, lessThan(60));
    expect(dragged, greaterThanOrEqualTo(25));
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
    expect(host.opacityCalls.last, dragged);

    await tester.tap(find.byKey(const ValueKey('settings:desktop-widget:opacity-dec')));
    await tester.pumpAndSettle();
    expect(container.read(desktopWidgetOpacityProvider), (dragged - 5).clamp(25, 100));

    await tester.tap(find.byKey(const ValueKey('settings:desktop-widget:opacity-reset')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
  });

  r9TestWidgets('settings opacity slider commits final preview if unmounted mid-drag', (tester) async {
    final spyStore = _SpyPrefsStore({
      'desktop_widget_enabled': true,
      kDesktopWidgetOpacityPrefKey: 60,
    });
    SharedPreferencesStorePlatform.instance = spyStore;
    SharedPreferences.resetStatic();

    final db = createTestDatabase();
    addTearDown(db.close);
    final host = _OpacityHost();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
        desktopWidgetSupportedProvider.overrideWithValue(true),
        desktopWidgetHostServiceProvider.overrideWithValue(host),
        desktopWidgetWorkAreaProvider.overrideWithValue(
          () async => const Rect.fromLTWH(0, 0, 1920, 1040),
        ),
      ],
    );
    addTearDown(container.dispose);

    final runtime = container.read(desktopWidgetRuntimeProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await container.read(desktopWidgetStateProvider.notifier).loaded();
    await container.read(desktopWidgetOpacityProvider.notifier).loaded();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: R9DesktopWidgetSettingsEntry(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    spyStore.clearWrites();
    host.opacityCalls.clear();

    final sliderFinder = find.byKey(
      const ValueKey('settings:desktop-widget:opacity-slider'),
    );
    final center = tester.getCenter(sliderFinder);
    final gesture = await tester.startGesture(center);
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();

    final previewed = container.read(desktopWidgetOpacityProvider);
    expect(previewed, lessThan(60));
    expect(previewed, greaterThanOrEqualTo(25));
    // Preview alone has not written disk yet.
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 0);

    // Unmount settings mid-drag (before pointer up / onChangeEnd).
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 10));

    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), previewed);
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);

    // Releasing the orphaned pointer after unmount must not throw or rewrite.
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
    runtime.dispose();
  });

  r9TestWidgets('settings opacity slider unmount does not overwrite newer commit or preview', (tester) async {
    final spyStore = _SpyPrefsStore({
      'desktop_widget_enabled': true,
      kDesktopWidgetOpacityPrefKey: 60,
    });
    SharedPreferencesStorePlatform.instance = spyStore;
    SharedPreferences.resetStatic();

    final db = createTestDatabase();
    addTearDown(db.close);
    final host = _OpacityHost();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
        desktopWidgetSupportedProvider.overrideWithValue(true),
        desktopWidgetHostServiceProvider.overrideWithValue(host),
        desktopWidgetWorkAreaProvider.overrideWithValue(
          () async => const Rect.fromLTWH(0, 0, 1920, 1040),
        ),
      ],
    );
    addTearDown(container.dispose);

    final runtime = container.read(desktopWidgetRuntimeProvider);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    await container.read(desktopWidgetStateProvider.notifier).loaded();
    await container.read(desktopWidgetOpacityProvider.notifier).loaded();

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.light(),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: R9DesktopWidgetSettingsEntry(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    spyStore.clearWrites();
    final sliderFinder = find.byKey(
      const ValueKey('settings:desktop-widget:opacity-slider'),
    );
    final gesture = await tester.startGesture(tester.getCenter(sliderFinder));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump();
    final previewed = container.read(desktopWidgetOpacityProvider);
    expect(previewed, lessThan(60));

    // A newer authoritative commit arrives before unmount.
    await container.read(desktopWidgetOpacityProvider.notifier).set(100);
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 10));

    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
    expect(spyStore.writesFor(kDesktopWidgetOpacityPrefKey), 1);
    runtime.dispose();
  });

  r9TestWidgets('floating panel header does not overflow at minimum 260px width', (tester) async {
    await tester.binding.setSurfaceSize(const Size(260, 200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = _OpacityWidgetController(initialOpacity: 80);
    addTearDown(controller.dispose);

    for (final locale in const [Locale('zh'), Locale('en')]) {
      for (final scale in const [1.0, 1.25]) {
        await tester.pumpWidget(
          DesktopWidgetApp(
            controller: controller,
            locale: locale,
            themeMode: ThemeMode.light,
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$locale @ $scale');
      }
    }
  });
}

class _BridgedHost implements DesktopWidgetHostService {
  _BridgedHost(this._inner, this._bridge);

  final _OpacityHost _inner;
  final _SimulatedNativeBridge _bridge;

  @override
  bool get isSupported => _inner.isSupported;

  @override
  void setCallbacks(DesktopWidgetHostCallbacks? callbacks) {
    _inner.setCallbacks(callbacks);
  }

  @override
  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  }) async {
    _bridge.opacityPercent = normalizeDesktopWidgetOpacity(opacityPercent);
    await _inner.show(
      id: id,
      bounds: bounds,
      alwaysOnTop: alwaysOnTop,
      locked: locked,
      opacityPercent: _bridge.opacityPercent,
    );
  }

  @override
  Future<void> hide({String? id}) => _inner.hide(id: id);

  @override
  Future<bool> isVisible() => _inner.isVisible();

  @override
  Future<void> setLocked(bool locked) => _inner.setLocked(locked);

  @override
  Future<void> setOpacity(int opacityPercent) =>
      _bridge.onHostSetOpacity(opacityPercent);

  @override
  Future<void> refresh() => _inner.refresh();

  @override
  Future<void> dispose() => _inner.dispose();
}
