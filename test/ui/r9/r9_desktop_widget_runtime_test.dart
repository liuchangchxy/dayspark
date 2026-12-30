import 'dart:async';

import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/desktop_widget_provider.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/providers/theme_provider.dart';
import 'package:dayspark/infrastructure/platform/desktop_shell_service_contract.dart';
import 'package:dayspark/infrastructure/platform/desktop_widget_service.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_app.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_data.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_runtime.dart';
import 'package:flutter/material.dart'
    show Locale, MaterialApp, Rect, Size, ThemeMode, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import '../../support/fake_notification_os.dart';

/// Records host calls so runtime reconcilation can be asserted without a
/// native window.
class _FakeDesktopWidgetHost implements DesktopWidgetHostService {
  @override
  bool get isSupported => true;

  DesktopWidgetHostCallbacks? callbacks;
  final List<({String id, Rect bounds, bool alwaysOnTop, bool locked})> shown = [];
  final List<String?> hidden = [];
  final List<bool> lockedCalls = [];
  final List<int> opacityCalls = [];
  int refreshCalls = 0;
  int disposeCalls = 0;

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
    shown.add((id: id, bounds: bounds, alwaysOnTop: alwaysOnTop, locked: locked));
  }

  @override
  Future<void> hide({String? id}) async {
    hidden.add(id);
  }

  @override
  Future<bool> isVisible() async => shown.isNotEmpty;

  @override
  Future<void> setLocked(bool locked) async {
    lockedCalls.add(locked);
  }

  @override
  Future<void> setOpacity(int opacityPercent) async {
    opacityCalls.add(opacityPercent);
  }

  @override
  Future<void> refresh() async {
    refreshCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

/// One work area big enough for three 320-wide panels to step left.
const Rect _workArea = Rect.fromLTWH(0, 0, 1920, 1040);

class _FakeWidgetController extends ValueNotifier<int>
    implements DesktopWidgetController {
  _FakeWidgetController() : super(0);

  @override
  bool get alwaysOnTop => true;

  @override
  int get opacityPercent => 100;

  @override
  int get dataRevision => value;

  @override
  Future<DesktopWidgetSnapshot> loadSnapshot() async =>
      DesktopWidgetSnapshot(date: DateTime(2026, 12, 30));

  @override
  Future<bool> toggle(DesktopWidgetRow row) async => true;

  @override
  Future<bool> quickAdd(String text) async => true;

  @override
  Future<void> setAlwaysOnTop(bool value) async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> openMain({String? location}) async {}

  @override
  Future<void> startDrag() async {}

  @override
  Future<void> setOpacity(int percent, {bool persist = true}) async {}

  @override
  Future<void> startResize(DesktopWidgetResizeEdge edge) async {}
}

void main() {
  late _FakeDesktopWidgetHost host;
  late ProviderContainer container;

  Future<DesktopWidgetRuntime> boot({Map<String, Object> prefs = const {}}) async {
    SharedPreferences.setMockInitialValues({'desktop_widget_enabled': false, ...prefs});
    final db = createTestDatabase();
    addTearDown(db.close);
    host = _FakeDesktopWidgetHost();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        notificationServiceProvider.overrideWithValue(FakeNotificationOs()),
        desktopWidgetSupportedProvider.overrideWithValue(true),
        desktopWidgetHostServiceProvider.overrideWithValue(host),
        desktopWidgetWorkAreaProvider.overrideWithValue(() async => _workArea),
      ],
    );
    addTearDown(container.dispose);
    final runtime = container.read(desktopWidgetRuntimeProvider);
    await runtime.settled;
    return runtime;
  }

  group('desktop widget runtime (P3-1)', () {
    test('turning the switch on shows primary at the bottom-right default', () async {
      final runtime = await boot();

      expect(host.shown, isEmpty);
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;

      expect(host.shown, hasLength(1));
      final call = host.shown.single;
      expect(call.id, kPrimaryDesktopWidgetId);
      expect(call.bounds, const Rect.fromLTWH(1584, 604, 320, 420));
      expect(call.alwaysOnTop, isTrue);
      expect(call.locked, isFalse);
      expect(container.read(desktopWidgetStateProvider).instances, hasLength(1));
    });

    test('addInstance creates the next slot, steps left and stops at three', () async {
      final runtime = await boot();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;

      final first = await runtime.addInstance();
      await runtime.settled;
      expect(first, 'secondary-1');
      expect(container.read(desktopWidgetEnabledProvider), isTrue);
      expect(
        host.shown.where((call) => call.id == 'secondary-1').single.bounds,
        const Rect.fromLTWH(1248, 604, 320, 420),
      );

      final second = await runtime.addInstance();
      await runtime.settled;
      expect(second, 'secondary-2');
      expect(
        host.shown.where((call) => call.id == 'secondary-2').single.bounds,
        const Rect.fromLTWH(912, 604, 320, 420),
      );

      expect(await runtime.addInstance(), isNull);
      final state = container.read(desktopWidgetStateProvider);
      expect(state.instances.map((i) => i.id), ['primary', 'secondary-1', 'secondary-2']);
      expect(state.nextInstanceId(), isNull);
    });

    test('addInstance turns the switch on and shows the first free slot', () async {
      final runtime = await boot();
      expect(container.read(desktopWidgetEnabledProvider), isFalse);

      final id = await runtime.addInstance();
      await runtime.settled;

      expect(id, 'primary');
      expect(container.read(desktopWidgetEnabledProvider), isTrue);
      expect(host.shown.single.id, 'primary');
      expect(host.shown.single.bounds, const Rect.fromLTWH(1584, 604, 320, 420));
    });

    test('closing one panel hides only that panel; the last close turns the switch off', () async {
      final runtime = await boot();
      await runtime.addInstance();
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      expect(host.shown.map((call) => call.id), ['primary', 'secondary-1', 'secondary-2']);
      host.hidden.clear();

      host.callbacks!.onClose!('secondary-1');
      await runtime.settled;

      // The native window already hid itself; the runtime must not send a
      // second hide, and the other panels stay untouched.
      expect(host.hidden, isEmpty);
      expect(container.read(desktopWidgetEnabledProvider), isTrue);
      expect(container.read(desktopWidgetStateProvider).byId('secondary-2')!.visible, isTrue);
      expect(container.read(desktopWidgetStateProvider).byId('secondary-1')!.visible, isFalse);

      host.callbacks!.onClose!('secondary-2');
      await runtime.settled;
      expect(container.read(desktopWidgetEnabledProvider), isTrue);

      host.callbacks!.onClose!('primary');
      await runtime.settled;
      expect(container.read(desktopWidgetEnabledProvider), isFalse);
      expect(container.read(desktopWidgetStateProvider).visibleInstances, isEmpty);
    });

    test('alwaysOnTop is remembered per instance and follows that panel', () async {
      final runtime = await boot();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;

      host.callbacks!.onAlwaysOnTopChanged!('secondary-1', false);
      await Future<void>.delayed(Duration.zero);
      final state = container.read(desktopWidgetStateProvider);
      expect(state.byId('secondary-1')!.alwaysOnTop, isFalse);
      expect(state.primary!.alwaysOnTop, isTrue);
      final prefs = await SharedPreferences.getInstance();
      final saved = DesktopWidgetState.decode(prefs.getString(kDesktopWidgetStatePrefKey));
      expect(saved.byId('secondary-1')!.alwaysOnTop, isFalse);

      // Hide and show again: the panel keeps its own unpinned choice while
      // the other panels stay pinned.
      await runtime.setInstanceVisible('secondary-1', false);
      await runtime.settled;
      host.shown.clear();
      await runtime.setInstanceVisible('secondary-1', true);
      await runtime.settled;
      expect(host.shown.single.id, 'secondary-1');
      expect(host.shown.single.alwaysOnTop, isFalse);
      expect(container.read(desktopWidgetStateProvider).primary!.alwaysOnTop, isTrue);
    });

    test('bounds changes are saved per instance and restored after restart', () async {
      final runtime = await boot();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;

      host.callbacks!.onBoundsChanged!(
        const DesktopWidgetBoundsUpdate(
          id: 'secondary-1',
          bounds: Rect.fromLTWH(200, 140, 360, 500),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final saved = container.read(desktopWidgetStateProvider);
      expect(saved.byId('secondary-1')!.bounds, const Rect.fromLTWH(200, 140, 360, 500));
      expect(saved.primary!.bounds, const Rect.fromLTWH(1584, 604, 320, 420));
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(kDesktopWidgetStatePrefKey)!;
      container.dispose();

      // Cold start with the persisted JSON restores all three panels in place.
      final restarted = await boot(
        prefs: {kDesktopWidgetEnabledPrefKey: true, kDesktopWidgetStatePrefKey: raw},
      );
      expect(host.shown.map((call) => call.id).toSet(), {'primary', 'secondary-1', 'secondary-2'});
      expect(
        host.shown.where((call) => call.id == 'secondary-1').single.bounds,
        const Rect.fromLTWH(200, 140, 360, 500),
      );
      expect(
        host.shown.where((call) => call.id == 'primary').single.bounds,
        const Rect.fromLTWH(1584, 604, 320, 420),
      );
      restarted.dispose();
    });

    test('setInstanceVisible hides one panel and removeInstance forgets it', () async {
      final runtime = await boot();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      await runtime.addInstance();
      await runtime.settled;
      host.hidden.clear();

      await runtime.setInstanceVisible('secondary-1', false);
      await runtime.settled;
      expect(host.hidden, ['secondary-1']);
      expect(container.read(desktopWidgetEnabledProvider), isTrue);

      await runtime.removeInstance('secondary-2');
      await runtime.settled;
      expect(host.hidden, contains('secondary-2'));
      final ids = container.read(desktopWidgetStateProvider).instances.map((i) => i.id).toList();
      expect(ids, ['primary', 'secondary-1']);
      expect(container.read(desktopWidgetStateProvider).byId('secondary-1')!.visible, isFalse);

      await runtime.removeInstance('primary');
      await runtime.settled;
      expect(host.hidden.last, 'primary');
      expect(container.read(desktopWidgetEnabledProvider), isFalse);
      expect(container.read(desktopWidgetStateProvider).instances.map((i) => i.id), [
        'secondary-1',
      ]);
    });

    test('a persisted invisible instance is not shown on restore', () async {
      final raw = DesktopWidgetState(
        instances: const [
          DesktopWidgetInstance(id: 'primary', x: 100, y: 100, width: 320, height: 420),
          DesktopWidgetInstance(
            id: 'secondary-1',
            x: 500,
            y: 100,
            width: 320,
            height: 420,
            visible: false,
          ),
        ],
      ).encode();
      await boot(prefs: {kDesktopWidgetEnabledPrefKey: true, kDesktopWidgetStatePrefKey: raw});
      expect(host.shown.map((call) => call.id), ['primary']);
      expect(host.hidden, isEmpty);
    });

    test('re-enabling with only a hidden instance shows it exactly once', () async {
      final runtime = await boot();
      await runtime.addInstance();
      await runtime.settled;
      expect(host.shown.map((call) => call.id), ['primary']);

      host.callbacks!.onClose!('primary');
      await runtime.settled;
      expect(container.read(desktopWidgetEnabledProvider), isFalse);
      expect(container.read(desktopWidgetStateProvider).byId('primary')!.visible, isFalse);

      host.shown.clear();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;

      expect(host.shown.map((call) => call.id), ['primary']);
      expect(container.read(desktopWidgetStateProvider).visibleInstances.map((i) => i.id), [
        'primary',
      ]);
    });

    test('removeInstance waits for an in-flight sync before mutating and hiding', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      SharedPreferences.setMockInitialValues({'desktop_widget_enabled': false});
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _FakeDesktopWidgetHost();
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
            return Future<Rect>.value(_workArea);
          }),
        ],
      );
      addTearDown(container.dispose);
      final runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;

      // Turn on while workArea is stalled inside _syncNow().
      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      // Seed state with primary so removeInstance finds it, and verify
      // removeInstance does not complete or call hide while _syncNow holds _syncTail.
      var removeFinished = false;
      final removeFuture = runtime.removeInstance('primary').then((_) {
        removeFinished = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(removeFinished, isFalse);
      expect(host.hidden, isEmpty);

      // Release the stalled sync: _syncNow shows primary, then removeInstance
      // runs next on _syncTail, removes it, hides it, and turns the switch off.
      gateArmed = false;
      workAreaGate.complete(_workArea);
      await removeFuture;
      await runtime.settled;

      expect(removeFinished, isTrue);
      expect(host.hidden, ['primary']);
      expect(container.read(desktopWidgetStateProvider).instances, isEmpty);
      expect(container.read(desktopWidgetEnabledProvider), isFalse);
    });

    test('concurrent bounds edit during stalled sync is preserved', () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      SharedPreferences.setMockInitialValues({'desktop_widget_enabled': false});
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _FakeDesktopWidgetHost();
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
            return Future<Rect>.value(_workArea);
          }),
        ],
      );
      addTearDown(container.dispose);
      final runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;

      await runtime.addInstance();
      await runtime.settled;
      await runtime.setInstanceVisible('primary', false);
      await runtime.settled;

      // Re-show stalls at _workArea(); mutate bounds and pin while stalled.
      gateArmed = true;
      final showFuture = runtime.setInstanceVisible('primary', true);
      await workAreaEntered.future;

      const updatedBounds = Rect.fromLTWH(120, 90, 380, 520);
      host.callbacks!.onBoundsChanged!(
        const DesktopWidgetBoundsUpdate(id: 'primary', bounds: updatedBounds),
      );
      host.callbacks!.onAlwaysOnTopChanged!('primary', false);

      gateArmed = false;
      workAreaGate.complete(_workArea);
      await showFuture;
      await runtime.settled;

      final saved = container.read(desktopWidgetStateProvider).byId('primary')!;
      expect(saved.bounds, updatedBounds);
      expect(saved.alwaysOnTop, isFalse);
    });

    test('addInstance, setInstanceVisible, and onClose wait on _syncTail',
        () async {
      final workAreaEntered = Completer<void>();
      final workAreaGate = Completer<Rect>();
      var gateArmed = false;

      SharedPreferences.setMockInitialValues({'desktop_widget_enabled': false});
      final db = createTestDatabase();
      addTearDown(db.close);
      host = _FakeDesktopWidgetHost();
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
            return Future<Rect>.value(_workArea);
          }),
        ],
      );
      addTearDown(container.dispose);
      final runtime = container.read(desktopWidgetRuntimeProvider);
      await runtime.settled;

      gateArmed = true;
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await workAreaEntered.future;

      var addFinished = false;
      var hideFinished = false;
      final addFuture = runtime.addInstance().then((id) {
        addFinished = true;
        return id;
      });
      final hideFuture = runtime.setInstanceVisible('primary', false).then((_) {
        hideFinished = true;
      });
      host.callbacks!.onClose!('primary');
      await Future<void>.delayed(Duration.zero);

      expect(addFinished, isFalse);
      expect(hideFinished, isFalse);

      gateArmed = false;
      workAreaGate.complete(_workArea);
      final addedId = await addFuture;
      await hideFuture;
      await runtime.settled;

      expect(addedId, 'secondary-1');
      expect(
        container.read(desktopWidgetStateProvider).byId('primary')!.visible,
        isFalse,
      );
      expect(
        container.read(desktopWidgetStateProvider).byId('secondary-1')!.visible,
        isTrue,
      );
    });

    test('onDataChanged marks main-engine tables updated', () async {
      await boot();
      final db = container.read(databaseProvider);
      var todoEmissions = 0;
      var eventEmissions = 0;
      var allocationEmissions = 0;
      var instanceStateEmissions = 0;
      final subs = [
        db.select(db.todos).watch().listen((_) => todoEmissions++),
        db.select(db.events).watch().listen((_) => eventEmissions++),
        db
            .select(db.taskAllocations)
            .watch()
            .listen((_) => allocationEmissions++),
        db
            .select(db.taskInstanceStates)
            .watch()
            .listen((_) => instanceStateEmissions++),
      ];
      addTearDown(() async {
        for (final sub in subs) {
          await sub.cancel();
        }
      });

      // Wait for initial Drift stream emissions.
      for (
        var i = 0;
        i < 50 &&
            (todoEmissions == 0 ||
                eventEmissions == 0 ||
                allocationEmissions == 0 ||
                instanceStateEmissions == 0);
        i++
      ) {
        await pumpEventQueue(times: 5);
      }
      final beforeTodo = todoEmissions;
      final beforeEvent = eventEmissions;
      final beforeAlloc = allocationEmissions;
      final beforeState = instanceStateEmissions;

      host.callbacks!.onDataChanged!();
      for (
        var i = 0;
        i < 50 &&
            (todoEmissions <= beforeTodo ||
                eventEmissions <= beforeEvent ||
                allocationEmissions <= beforeAlloc ||
                instanceStateEmissions <= beforeState);
        i++
      ) {
        await pumpEventQueue(times: 5);
      }

      expect(todoEmissions, greaterThan(beforeTodo));
      expect(eventEmissions, greaterThan(beforeEvent));
      expect(allocationEmissions, greaterThan(beforeAlloc));
      expect(instanceStateEmissions, greaterThan(beforeState));
    });

    test('appearance and locale changes schedule widget host refresh', () async {
      final runtime = await boot();
      await container.read(desktopWidgetEnabledProvider.notifier).set(true);
      await runtime.settled;
      host.refreshCalls = 0;

      await container.read(themeModeProvider.notifier).setThemeMode(ThemeMode.dark);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(host.refreshCalls, 1);

      await container.read(themeColorProvider.notifier).setAccent(AppAccent.blue);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(host.refreshCalls, 2);

      await container.read(themeStyleProvider.notifier).setStyle(AppThemeStyle.mist);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(host.refreshCalls, 3);

      await container
          .read(textScaleOptionProvider.notifier)
          .setOption(TextScaleOption.large);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(host.refreshCalls, 4);

      await container.read(localeProvider.notifier).setLocale(const Locale('en'));
      await Future<void>.delayed(const Duration(milliseconds: 350));
      expect(host.refreshCalls, 5);
    });
  });

  testWidgets('DesktopWidgetApp rebuilds on appearanceListenable updates', (
    tester,
  ) async {
    final notifier = ValueNotifier<DesktopWidgetAppearance>(
      const DesktopWidgetAppearance(
        locale: Locale('zh'),
        themeMode: ThemeMode.light,
        accent: AppAccent.terracotta,
        style: AppThemeStyle.paper,
        textScale: 1.0,
      ),
    );
    addTearDown(notifier.dispose);
    final controller = _FakeWidgetController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      DesktopWidgetApp(
        controller: controller,
        appearanceListenable: notifier,
      ),
    );
    await tester.pumpAndSettle();

    var app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('zh'));
    expect(app.themeMode, ThemeMode.light);

    notifier.value = const DesktopWidgetAppearance(
      locale: Locale('en'),
      themeMode: ThemeMode.dark,
      accent: AppAccent.blue,
      style: AppThemeStyle.mist,
      textScale: 1.12,
    );
    await tester.pumpAndSettle();

    app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.locale, const Locale('en'));
    expect(app.themeMode, ThemeMode.dark);
  });

  test('noop shell accepts the tray add-widget callback', () async {
    const shell = NoopDesktopShellService();
    await shell.initialize(
      onCaptureRequested: () {},
      onQuit: () async {},
      onCaptureDismissed: () {},
      onAddDesktopWidget: () {},
    );
    expect(shell.isSupported, isFalse);
  });

  test('tray add-desktop-widget label exists in both locales', () {
    expect(lookupAppLocalizations(const Locale('en')).trayAddDesktopWidget, 'Add desktop widget');
    expect(lookupAppLocalizations(const Locale('zh')).trayAddDesktopWidget, '添加桌面小组件');
  });

  test('default slot placement steps left and stays inside the work area', () {
    final slot0 = defaultDesktopWidgetBoundsForSlot(_workArea, 0);
    final slot1 = defaultDesktopWidgetBoundsForSlot(_workArea, 1);
    final slot2 = defaultDesktopWidgetBoundsForSlot(_workArea, 2);
    expect(slot0.left - slot1.left, kDesktopWidgetDefaultSize.width + 16);
    expect(slot1.left - slot2.left, kDesktopWidgetDefaultSize.width + 16);
    expect(slot0.top, slot1.top);
    expect(slot1.top, slot2.top);

    const narrow = Rect.fromLTWH(0, 0, 700, 500);
    final clamped = defaultDesktopWidgetBoundsForSlot(narrow, 2);
    expect(narrow.contains(clamped.center), isTrue);
    expect(clamped.size, kDesktopWidgetDefaultSize);
  });

  test('nextInstanceId skips taken slots and respects the cap', () {
    const empty = DesktopWidgetState.empty;
    expect(empty.nextInstanceId(), 'primary');
    final withPrimary = empty.upsert(DesktopWidgetInstance.defaults());
    expect(withPrimary.nextInstanceId(), 'secondary-1');
    final three = withPrimary
        .upsert(DesktopWidgetInstance.defaults(id: 'secondary-1'))
        .upsert(DesktopWidgetInstance.defaults(id: 'secondary-2'));
    expect(three.nextInstanceId(), isNull);
    expect(three.isAtCapacity, isTrue);
    expect(three.remove('secondary-1').nextInstanceId(), 'secondary-1');
  });

  test('restore places an added panel at its slot default, not primary', () {
    final bounds = restoreDesktopWidgetBounds(
      DesktopWidgetState.empty,
      _workArea,
      id: 'secondary-1',
    );
    expect(bounds, const Rect.fromLTWH(1248, 604, 320, 420));
    expect(
      restoreDesktopWidgetBounds(DesktopWidgetState.empty, _workArea, id: 'primary').size,
      const Size(320, 420),
    );
  });
}
