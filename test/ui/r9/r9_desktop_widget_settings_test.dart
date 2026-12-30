import 'package:dayspark/domain/providers/desktop_widget_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/infrastructure/platform/desktop_widget_service.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_runtime.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

class _RecordingHost implements DesktopWidgetHostService {
  @override
  bool get isSupported => true;

  final List<String> shown = [];
  final List<String?> hidden = [];
  final List<int> opacityCalls = [];
  int refreshCalls = 0;

  @override
  void setCallbacks(DesktopWidgetHostCallbacks? callbacks) {}

  @override
  Future<void> show({
    required String id,
    required Rect bounds,
    required bool alwaysOnTop,
    required bool locked,
    int opacityPercent = 100,
  }) async {
    shown.add(id);
  }

  @override
  Future<void> hide({String? id}) async {
    hidden.add(id);
  }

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

/// Brings [finder] fully into view above the bottom edge before tapping. The
/// General settings column scrolls inside `R9SettingsScroll`, so plain
/// `ensureVisible` can leave a row just under the fold.
Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 160, scrollable: find.byType(Scrollable).last);
  await tester.pumpAndSettle();
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

void main() {
  late _RecordingHost host;

  Future<void> openGeneral(WidgetTester tester, {Locale locale = const Locale('en')}) async {
    host = _RecordingHost();
    await pumpR9App(
      tester,
      locale: locale,
      desktop: true,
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
  }

  Future<void> enableMasterSwitch(WidgetTester tester) async {
    final master = find.byKey(const ValueKey('settings:desktop-widget'));
    await _reveal(tester, master);
    // The runtime is normally created by the app shell at launch; in this
    // isolated settings test, boot it explicitly so the switch has an owner.
    final container = ProviderScope.containerOf(tester.element(master));
    container.read(desktopWidgetRuntimeProvider);
    await tester.pumpAndSettle();
    await tester.tap(master);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('master switch off disables row actions and add panel', (tester) async {
    await openGeneral(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('settings:desktop-widget'))),
    );
    container.read(desktopWidgetRuntimeProvider);
    await tester.pumpAndSettle();
    // Seed one persisted panel while the master switch stays off.
    await container.read(desktopWidgetStateProvider.notifier).upsert(
      const DesktopWidgetInstance(id: 'primary', x: 0, y: 0, width: 320, height: 420),
    );
    await tester.pumpAndSettle();

    expect(container.read(desktopWidgetEnabledProvider), isFalse);
    final add = find.byKey(const ValueKey('settings:desktop-widget:add'));
    await _reveal(tester, add);
    expect(tester.widget<R9Button>(add).onPressed, isNull);
    final toggle = find.byKey(const ValueKey('settings:desktop-widget:visible:primary'));
    await _reveal(tester, toggle);
    expect(tester.widget<R9Switch>(toggle).onChanged, isNull);
    final remove = find.byKey(const ValueKey('settings:desktop-widget:remove:primary'));
    await _reveal(tester, remove);
    expect(tester.widget<R9IconButton>(remove).onPressed, isNull);
    expect(find.textContaining('Turn on “Show desktop widget” above first'), findsOneWidget);

    // Tapping the disabled actions cannot silently turn the master switch on.
    await tester.tap(add, warnIfMissed: false);
    await tester.tap(toggle, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(container.read(desktopWidgetEnabledProvider), isFalse);
    expect(container.read(desktopWidgetStateProvider).instances, hasLength(1));
    expect(host.shown, isEmpty);
  });

  r9TestWidgets('lists panels, adds up to three and disables the add button', (tester) async {
    await openGeneral(tester);

    expect(find.byKey(const ValueKey('settings:desktop-widget')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings:desktop-widget:instance:primary')), findsNothing);
    await enableMasterSwitch(tester);
    await tester.pumpAndSettle();
    expect(host.shown, ['primary']);
    expect(find.text('Panel 1'), findsOneWidget);
    final add = find.byKey(const ValueKey('settings:desktop-widget:add'));
    await _reveal(tester, add);
    expect(find.descendant(of: add, matching: find.text('Add panel')), findsOneWidget);

    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(host.shown, ['primary', 'secondary-1']);
    final container = ProviderScope.containerOf(
      tester.element(find.byKey(const ValueKey('settings:desktop-widget'))),
    );
    expect(container.read(desktopWidgetEnabledProvider), isTrue);

    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(host.shown, ['primary', 'secondary-1', 'secondary-2']);
    expect(find.text('Panel 2'), findsOneWidget);
    expect(find.text('Panel 3'), findsOneWidget);
    expect(find.descendant(of: add, matching: find.text('All 3 panels added')), findsOneWidget);
    // At the cap the button is disabled: tapping it adds nothing.
    await tester.tap(add, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(container.read(desktopWidgetStateProvider).instances, hasLength(3));
  });

  r9TestWidgets('hides and removes a single panel from its row after confirming', (tester) async {
    await openGeneral(tester);
    await enableMasterSwitch(tester);
    await tester.pumpAndSettle();
    final add = find.byKey(const ValueKey('settings:desktop-widget:add'));
    await _reveal(tester, add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(host.shown, ['primary', 'secondary-1']);

    final toggle = find.byKey(const ValueKey('settings:desktop-widget:visible:secondary-1'));
    await _reveal(tester, toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(host.hidden, ['secondary-1']);

    final container = ProviderScope.containerOf(tester.element(toggle));
    expect(container.read(desktopWidgetStateProvider).byId('secondary-1')!.visible, isFalse);
    expect(container.read(desktopWidgetStateProvider).primary!.visible, isTrue);

    final remove = find.byKey(const ValueKey('settings:desktop-widget:remove:secondary-1'));
    await _reveal(tester, remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    // Removal asks first; cancelling keeps the panel.
    expect(find.text('Remove this panel?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      container.read(desktopWidgetStateProvider).instances.map((i) => i.id),
      ['primary', 'secondary-1'],
    );

    await _reveal(tester, remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove panel').last);
    await tester.pumpAndSettle();
    expect(container.read(desktopWidgetStateProvider).instances.map((i) => i.id), ['primary']);
    expect(find.text('Panel 2'), findsNothing);
    expect(find.text('Add panel'), findsOneWidget);
  });

  r9TestWidgets('uses Chinese labels', (tester) async {
    await openGeneral(tester, locale: const Locale('zh'));
    await enableMasterSwitch(tester);
    final add = find.byKey(const ValueKey('settings:desktop-widget:add'));
    await _reveal(tester, add);
    expect(find.text('添加悬浮窗'), findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(find.text('悬浮窗 1'), findsOneWidget);
  });
}
