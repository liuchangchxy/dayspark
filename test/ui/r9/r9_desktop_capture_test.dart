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
  VoidCallback? onCaptureRequested;
  Future<void> Function()? onQuit;
  final List<DesktopCaptureWindowState> exited = <DesktopCaptureWindowState>[];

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
  }) async {
    this.onCaptureRequested = onCaptureRequested;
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
  Future<void> exitCaptureMode(DesktopCaptureWindowState previous) async {
    exited.add(previous);
    visible = previous.visible;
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
      // The real window is 460x260 including the native frame, so the Flutter
      // view is even smaller than this.
      tester.view.physicalSize = const Size(460, 260);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('保存').hitTestable(), findsOneWidget);

      await tester.enterText(find.byType(TextField), '周五下午三点写论文');
      await tester.pump();
      expect(find.textContaining('识别到'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('保存').hitTestable(), findsOneWidget);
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
