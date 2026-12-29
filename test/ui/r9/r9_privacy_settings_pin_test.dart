import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

const _pin = '1234';
const _iterations = 200;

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

List<Override> _overrides() => [
  privacyLockStoreProvider.overrideWithValue(
    PrivacyLockStore(iterations: _iterations),
  ),
  biometricAuthenticatorProvider.overrideWithValue(_FakeBiometric()),
  privacyScreenSecurityProvider.overrideWithValue(_FakeScreenSecurity()),
  privacyLockSurfacesProvider.overrideWithValue(
    PrivacyLockSurfaces(
      reconcileNotifications: () async {},
      refreshWidget: () async {},
    ),
  ),
];

Future<void> _enableLock(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('privacy:lock-toggle')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('privacy:pin-new')), _pin);
  await tester.enterText(
    find.byKey(const ValueKey('privacy:pin-confirm')),
    _pin,
  );
  await tester.tap(find.byKey(const ValueKey('privacy:pin-confirm-submit')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('privacy:change-pin')), findsOneWidget);
}

Future<void> _submitChange(
  WidgetTester tester, {
  required String current,
  required String next,
  required String confirm,
}) async {
  await tester.enterText(find.byKey(const ValueKey('privacy:pin-old')), current);
  await tester.enterText(find.byKey(const ValueKey('privacy:pin-new')), next);
  await tester.enterText(
    find.byKey(const ValueKey('privacy:pin-confirm')),
    confirm,
  );
  await tester.tap(find.byKey(const ValueKey('privacy:pin-confirm-submit')));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpPrivacy(WidgetTester tester) async {
    await pumpR9App(
      tester,
      desktop: true,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'privacy'},
      overrides: _overrides(),
    );
    expect(find.byType(R9SettingsPage), findsOneWidget);
  }

  r9TestWidgets('changing the PIN to the current one reports a dedicated error', (
    tester,
  ) async {
    await pumpPrivacy(tester);
    await _enableLock(tester);

    final changePin = find.byKey(const ValueKey('privacy:change-pin'));
    await tester.ensureVisible(changePin);
    await tester.pumpAndSettle();
    await tester.tap(changePin);
    await tester.pumpAndSettle();
    await _submitChange(tester, current: '1234', next: '1234', confirm: '1234');
    expect(
      find.text('The new PIN must be different from the current PIN'),
      findsOneWidget,
    );
    expect(find.text('PINs do not match'), findsNothing);

    // A really different PIN still changes.
    await _submitChange(tester, current: '1234', next: '5678', confirm: '5678');
    expect(find.text('PIN updated'), findsOneWidget);
    expect(await const PrivacyLockStore(iterations: _iterations).verifyPin('5678'), isTrue);
  });

  r9TestWidgets('desktop lock now locks immediately and shows the unlock screen', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await pumpPrivacy(tester);
      await _enableLock(tester);
      final lockNow = find.byKey(const ValueKey('privacy:lock-now'));
      expect(lockNow, findsOneWidget);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);

      await tester.ensureVisible(lockNow);
      await tester.pumpAndSettle();
      await tester.tap(lockNow);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9SettingsPage)),
      );
      final lock = container.read(privacyLockProvider);
      expect(lock.locked, isTrue);
      expect(lock.showAppSwitcherCover, isFalse);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
