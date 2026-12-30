import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/desktop_widget_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/infrastructure/platform/desktop_widget_service.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_app.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_data.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_runtime.dart';
import 'package:flutter/foundation.dart' show ValueKey, ValueNotifier;
import 'package:flutter/material.dart'
    show Locale, Rect, Scrollable, Slider, ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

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
  _OpacityWidgetController() : super(0);

  @override
  bool get alwaysOnTop => true;

  final List<int> opacityCalls = [];

  @override
  Future<DesktopWidgetSnapshot> loadSnapshot() async =>
      DesktopWidgetSnapshot(date: DateTime(2026, 12, 31));

  @override
  Future<bool> toggle(DesktopWidgetRow row) async => true;

  @override
  Future<bool> quickAdd(String text) async => true;

  @override
  Future<void> setAlwaysOnTop(bool value) async {}

  @override
  Future<void> setOpacity(int percent) async {
    opacityCalls.add(percent);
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

void main() {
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
    late ProviderContainer container;
    late DesktopWidgetRuntime runtime;

    Future<void> boot({Map<String, Object> prefs = const {}}) async {
      SharedPreferences.setMockInitialValues({
        'desktop_widget_enabled': true,
        ...prefs,
      });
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
      expect(container.read(desktopWidgetOpacityProvider), 40);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(kDesktopWidgetOpacityPrefKey);
      expect(raw, 40);
      container.dispose();

      await boot(prefs: {kDesktopWidgetOpacityPrefKey: raw!});
      expect(host.shown.single.opacityPercent, 40);
      runtime.dispose();
    });

    test('out-of-range persisted opacity is clamped before reaching native', () async {
      await boot(prefs: {kDesktopWidgetOpacityPrefKey: 5});
      expect(host.shown.single.opacityPercent, 25);
      expect(container.read(desktopWidgetOpacityProvider), 25);
      runtime.dispose();
    });

    test('slider changes stream to native, persist, and reset to 100%', () async {
      await boot();
      expect(host.shown.single.opacityPercent, 100);

      host.opacityCalls.clear();
      await runtime.setOpacity(55);
      await runtime.settled;
      expect(host.opacityCalls.last, 55);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 55);

      await runtime.setOpacity(1);
      await runtime.settled;
      expect(host.opacityCalls.last, 25);

      await runtime.setOpacity(300);
      await runtime.settled;
      expect(host.opacityCalls.last, 100);
      expect(container.read(desktopWidgetOpacityProvider), 100);
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
      runtime.dispose();
    });

    test('native panel opacity callback keeps shared preference in sync', () async {
      await boot();
      host.callbacks!.onOpacityChanged!('primary', 35);
      await runtime.settled;
      expect(container.read(desktopWidgetOpacityProvider), 35);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 35);
      runtime.dispose();
    });
  });

  r9TestWidgets('floating panel exposes continuous opacity control', (tester) async {
    SharedPreferences.setMockInitialValues({kDesktopWidgetOpacityPrefKey: 70});
    final controller = _OpacityWidgetController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      DesktopWidgetApp(
        controller: controller,
        locale: const Locale('en'),
        themeMode: ThemeMode.light,
      ),
    );
    await tester.pumpAndSettle();

    // Loads remembered opacity; state is shown once the control is opened.
    expect(find.byKey(const ValueKey('desktop-widget:opacity-value')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('desktop-widget:opacity')));
    await tester.pumpAndSettle();
    expect(find.text('70%'), findsOneWidget);

    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('desktop-widget:opacity-slider')),
    );
    expect(slider.min, kDesktopWidgetMinOpacityPercent.toDouble());
    expect(slider.max, kDesktopWidgetMaxOpacityPercent.toDouble());
    expect(slider.divisions, 75);

    // Continuous drag to 33%, then reset to 100%.
    await tester.drag(
      find.byKey(const ValueKey('desktop-widget:opacity-slider')),
      const Offset(-70, 0),
    );
    await tester.pumpAndSettle();
    expect(controller.opacityCalls.last, lessThan(70));
    expect(controller.opacityCalls.last, greaterThanOrEqualTo(25));

    await tester.tap(find.byKey(const ValueKey('desktop-widget:opacity-reset')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);
    expect(controller.opacityCalls.last, 100);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
  });

  r9TestWidgets('settings opacity row clamps and resets', (tester) async {
    SharedPreferences.setMockInitialValues({kDesktopWidgetOpacityPrefKey: 60});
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

    await tester.tap(find.byKey(const ValueKey('settings:desktop-widget:opacity-dec')));
    await tester.pumpAndSettle();
    expect(find.text('55%'), findsOneWidget);
    expect(host.opacityCalls, contains(55));

    await tester.tap(find.byKey(const ValueKey('settings:desktop-widget:opacity-reset')));
    await tester.pumpAndSettle();
    expect(find.text('100%'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kDesktopWidgetOpacityPrefKey), 100);
  });
}
