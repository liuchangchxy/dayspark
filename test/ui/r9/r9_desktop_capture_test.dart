import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/infrastructure/platform/desktop_shell_service.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/desktop_capture.dart';
import 'package:dayspark/ui/r9/format.dart';
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

const _pin = '1234';
const _iterations = 200;

class _FakeDesktopShell implements DesktopShellService {
  bool visible = true;
  bool supported = true;
  int showCalls = 0;
  int enterCalls = 0;
  int dragCalls = 0;
  VoidCallback? onCaptureRequested;
  VoidCallback? onCaptureDismissed;
  Future<void> Function()? onQuit;
  final List<DesktopCaptureWindowState> exited = <DesktopCaptureWindowState>[];
  final List<bool> exitRestoreFocus = <bool>[];

  DesktopCaptureWindowState snapshot = const DesktopCaptureWindowState(
    bounds: Rect.fromLTWH(120, 80, 1440, 960),
    visible: true,
    alwaysOnTop: false,
    skipTaskbar: false,
    maximized: true,
  );

  @override
  bool get isSupported => supported;

  @override
  Future<void> initialize({
    required VoidCallback onCaptureRequested,
    required Future<void> Function() onQuit,
    VoidCallback? onCaptureDismissed,
    VoidCallback? onAddDesktopWidget,
    Future<void> Function()? onHideToTray,
  }) async {
    this.onCaptureRequested = onCaptureRequested;
    this.onCaptureDismissed = onCaptureDismissed;
    this.onQuit = onQuit;
  }

  @override
  Future<bool> isMainWindowVisible() async => visible;

  @override
  Future<void> showMainWindow() async {
    showCalls++;
    visible = true;
  }

  @override
  Future<void> hideToTray() async {
    visible = false;
  }

  @override
  Future<DesktopCaptureWindowState> enterCaptureMode() async {
    enterCalls++;
    return DesktopCaptureWindowState(
      bounds: snapshot.bounds,
      visible: visible,
      alwaysOnTop: snapshot.alwaysOnTop,
      skipTaskbar: snapshot.skipTaskbar,
      maximized: snapshot.maximized,
    );
  }

  @override
  Future<void> exitCaptureMode(
    DesktopCaptureWindowState previous, {
    bool restoreFocus = true,
  }) async {
    exited.add(previous);
    exitRestoreFocus.add(restoreFocus);
    visible = previous.visible;
  }

  @override
  Future<void> beginCaptureDrag() async {
    dragCalls++;
  }

  @override
  Future<void> dispose() async {}
}

class _FakeBiometric implements BiometricAuthenticator {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> authenticate({required String reason}) async => false;
}

class _FakeScreenSecurity implements PrivacyScreenSecurity {
  @override
  Future<void> setEnabled(bool enabled) async {}
}

ProviderContainer containerOf(WidgetTester tester, Finder finder) =>
    ProviderScope.containerOf(tester.element(finder));

void main() {
  group('desktop L0 capture mode', () {
    r9TestWidgets('renders compact capture without main chrome and restores', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      expect(find.text('DaySpark'), findsOneWidget);

      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await tester.pumpAndSettle();

      expect(container.read(r9DesktopCaptureModeProvider), isTrue);
      expect(shell.enterCalls, 1);
      final surface = tester.widget<R9CaptureSurface>(
        find.byType(R9CaptureSurface),
      );
      expect(surface.mobile, isFalse);
      expect(find.byType(R9ComposerSurface), findsNothing);
      // Main top bar is hidden while the compact surface is mounted.
      expect(find.text('DaySpark'), findsNothing);
      final today = r9Day(DateTime.now());
      expect(find.text('今天 · ${r9Md(today)}'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(r9DesktopCaptureModeProvider), isFalse);
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(shell.exited, hasLength(1));
      final restored = shell.exited.single;
      expect(restored.bounds, shell.snapshot.bounds);
      expect(restored.alwaysOnTop, shell.snapshot.alwaysOnTop);
      expect(restored.skipTaskbar, shell.snapshot.skipTaskbar);
      expect(restored.maximized, isTrue);
      expect(restored.visible, isTrue);
      expect(find.text('DaySpark'), findsOneWidget);
    });

    r9TestWidgets('hides the mobile dock and restores it after submit', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      final db = await pumpR9App(
        tester,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      expect(find.byKey(const ValueKey('r9-dock-today')), findsOneWidget);

      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('r9-dock-today')), findsNothing);
      expect(find.byType(R9CaptureSurface), findsOneWidget);

      await tester.enterText(find.byType(TextField), '从悬浮窗记录');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final today = r9Day(DateTime.now());
      final row = (await db.select(db.todos).get()).single;
      expect(row.summary, '从悬浮窗记录');
      expect(row.dueDate, today);
      expect(row.dueHasTime, isFalse);
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byKey(const ValueKey('r9-dock-today')), findsOneWidget);
      expect(shell.exited, hasLength(1));
      expect(container.read(r9DesktopCaptureModeProvider), isFalse);
    });

    r9TestWidgets('fits the compact window and keeps save reachable with NLP', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      // The compact L0 window is frameless 420x180, so the Flutter view is
      // exactly that size.
      tester.view.physicalSize = const Size(420, 180);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('保存').hitTestable(), findsOneWidget);

      await tester.enterText(find.byType(TextField), '周五下午三点写论文');
      await tester.pump();
      expect(find.textContaining('识别到'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('保存').hitTestable(), findsOneWidget);
    });

    r9TestWidgets('compact capture stays usable with a long title and resumed draft', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      // A live draft with content is resumed instead of overwritten.
      container
          .read(r9ComposerProvider.notifier)
          .open(
            const R9ComposerSeed(
              kind: R9ComposerKind.todo,
              title: '已有草稿',
            ),
          );
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      tester.view.physicalSize = const Size(420, 180);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('有未完成草稿 · 继续编辑'), findsOneWidget);
      expect(find.text('保存').hitTestable(), findsOneWidget);
    });

    r9TestWidgets('blur preserves typed capture draft without stealing focus back', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      final db = await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      // main() wires the shell callback to dismissByBlur.
      shell.onCaptureDismissed = () {
        container.read(r9DesktopCaptureModeProvider.notifier).dismissByBlur();
      };
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '未提交的速记');
      await tester.pump();

      shell.onCaptureDismissed!.call();
      await tester.pumpAndSettle();

      expect(container.read(r9DesktopCaptureModeProvider), isFalse);
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(shell.exited, hasLength(1));
      expect(shell.exitRestoreFocus.single, isFalse);
      // A capture draft with user content survives minimized instead of being lost.
      final kept = container.read(r9ComposerProvider);
      expect(kept, isNotNull);
      expect(kept!.title, '未提交的速记');
      expect(kept.capture, isFalse);
      expect(await db.select(db.todos).get(), isEmpty);
    });

    r9TestWidgets('blur discards an untouched empty capture draft', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      final db = await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      shell.onCaptureDismissed = () {
        container.read(r9DesktopCaptureModeProvider.notifier).dismissByBlur();
      };
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await tester.pumpAndSettle();

      shell.onCaptureDismissed!.call();
      await tester.pumpAndSettle();

      expect(container.read(r9DesktopCaptureModeProvider), isFalse);
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(container.read(r9ComposerProvider), isNull);
      expect(await db.select(db.todos).get(), isEmpty);
    });

    r9TestWidgets('compact header drags the native window', (tester) async {
      final shell = _FakeDesktopShell();
      await pumpR9App(
        tester,
        desktop: true,
        overrides: [desktopShellServiceProvider.overrideWithValue(shell)],
      );
      final container = containerOf(tester, find.byType(R9AppShell));
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await tester.pumpAndSettle();

      await tester.drag(find.text('快速记录'), const Offset(30, 20));
      await tester.pumpAndSettle();
      expect(shell.dragCalls, greaterThanOrEqualTo(1));
    });

    test('waits for the privacy lock and returns to the hidden tray state', () async {
      SharedPreferences.setMockInitialValues({
        privacyLockEnabledPrefKey: true,
      });
      FlutterSecureStorage.setMockInitialValues({
        kPrivacyPinHashKey: hashPin(_pin, iterations: _iterations),
      });
      final shell = _FakeDesktopShell()..visible = false;
      final container = ProviderContainer(
        overrides: [
          desktopShellServiceProvider.overrideWithValue(shell),
          privacyLockStoreProvider.overrideWithValue(
            const PrivacyLockStore(iterations: _iterations),
          ),
          biometricAuthenticatorProvider.overrideWithValue(_FakeBiometric()),
          privacyScreenSecurityProvider.overrideWithValue(
            _FakeScreenSecurity(),
          ),
          privacyLockSurfacesProvider.overrideWithValue(
            const PrivacyLockSurfaces(
              reconcileNotifications: _noop,
              refreshWidget: _noop,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(privacyLockProvider.notifier)
          .initialize(applySurfaces: false);
      expect(container.read(privacyLockProvider).locked, isTrue);

      final request = container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      await Future<void>.delayed(Duration.zero);

      // The hidden lock screen was revealed, but capture waits for unlock.
      expect(shell.showCalls, 1);
      expect(shell.enterCalls, 0);
      expect(container.read(r9ComposerProvider), isNull);
      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9DesktopCaptureModeProvider), isFalse);

      expect(
        await container.read(privacyLockProvider.notifier).unlockWithPin(_pin),
        isTrue,
      );
      await request;

      expect(shell.enterCalls, 1);
      expect(container.read(r9DesktopCaptureModeProvider), isTrue);
      final draft = container.read(r9ComposerProvider)!;
      expect(draft.capture, isTrue);
      final today = r9Day(DateTime.now());
      expect(draft.captureDate, today);
      expect(draft.due, today);
      expect(draft.dueHasTime, isFalse);

      // Closing returns to the tray-hidden state because it started hidden.
      container.read(r9ComposerOpenProvider.notifier).state = false;
      await Future<void>.delayed(Duration.zero);
      expect(container.read(r9DesktopCaptureModeProvider), isFalse);
      expect(shell.exited, hasLength(1));
      expect(shell.exited.single.visible, isFalse);
      expect(shell.visible, isFalse);
    });
  });
}

Future<void> _noop() async {}
