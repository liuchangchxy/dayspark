import 'dart:convert';

import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/locale_provider.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/domain/records/record_scope.dart';
import 'package:dayspark/domain/records/reminder_reconciler.dart';
import 'package:dayspark/domain/records/writers/reminder_writer.dart';
import 'package:dayspark/infrastructure/platform/desktop_shell_service_contract.dart';
import 'package:dayspark/infrastructure/platform/home_widget_service.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:dayspark/infrastructure/platform/widget_command.dart';
import 'package:dayspark/main.dart' show handleTrayAddDesktopWidget;
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;

import '../../helpers/test_database.dart';
import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

const _pin = '1234';
const _iterations = 200;

String _pinHash(String pin) => hashPin(pin, iterations: _iterations);

Map<String, String> _pinStorage([String pin = _pin]) => {
  kPrivacyPinHashKey: _pinHash(pin),
};

Map<String, Object> _enabledPrefs({bool biometric = false}) => {
  privacyLockEnabledPrefKey: true,
  if (biometric) privacyLockBiometricPrefKey: true,
};

class _FakeBiometric implements BiometricAuthenticator {
  bool available = true;
  bool result = true;
  int calls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate({required String reason}) async {
    calls++;
    return result;
  }
}

class _FakeScreenSecurity implements PrivacyScreenSecurity {
  final List<bool> calls = <bool>[];

  @override
  Future<void> setEnabled(bool enabled) async {
    calls.add(enabled);
  }
}

class _SurfaceCounters {
  int reconciles = 0;
  int widgets = 0;

  PrivacyLockSurfaces get surfaces => PrivacyLockSurfaces(
    reconcileNotifications: () async => reconciles++,
    refreshWidget: () async => widgets++,
  );
}

List<Override> _lockOverrides({
  required _FakeBiometric biometric,
  required _FakeScreenSecurity screen,
  required _SurfaceCounters counters,
  int iterations = _iterations,
}) => [
  privacyLockStoreProvider.overrideWithValue(
    PrivacyLockStore(iterations: iterations),
  ),
  biometricAuthenticatorProvider.overrideWithValue(biometric),
  privacyScreenSecurityProvider.overrideWithValue(screen),
  privacyLockSurfacesProvider.overrideWithValue(counters.surfaces),
];

Future<void> _enterPin(WidgetTester tester, String pin) async {
  for (final digit in pin.split('')) {
    await tester.tap(find.byKey(ValueKey('privacy:digit-$digit')));
  }
  await tester.pump();
}

Future<void> _unlockWithPin(WidgetTester tester, [String pin = _pin]) async {
  await _enterPin(tester, pin);
  await tester.tap(find.byKey(const ValueKey('privacy:unlock')));
  await tester.pumpAndSettle();
}

Future<void> _submitPinDialog(
  WidgetTester tester, {
  String? current,
  String? next,
  String? confirm,
  Key? currentKey = const ValueKey('privacy:pin-current'),
  Key nextKey = const ValueKey('privacy:pin-new'),
  Key confirmKey = const ValueKey('privacy:pin-confirm'),
}) async {
  if (current != null) {
    await tester.enterText(find.byKey(currentKey!), current);
  }
  if (next != null) {
    await tester.enterText(find.byKey(nextKey), next);
  }
  if (confirm != null) {
    await tester.enterText(find.byKey(confirmKey), confirm);
  }
  await tester.tap(find.byKey(const ValueKey('privacy:pin-confirm-submit')));
  await tester.pumpAndSettle();
}

Finder _completeCheck(String summary) => find.byWidgetPredicate(
  (widget) => widget is R9Check && widget.semanticLabel == 'Complete $summary',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(tzdata.initializeTimeZones);

  group('privacy lock gate', () {
    r9TestWidgets('cold start obscures content and blocks tap-through', (
      tester,
    ) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      final todoId = await seedTodo(
        db,
        summary: 'Secret plans',
        dueDate: DateTime.now(),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
      expect(find.text('DaySpark is locked'), findsOneWidget);
      expect(find.text('Enter your PIN to unlock'), findsOneWidget);
      expect(
        tester.widgetList<AbsorbPointer>(find.byType(AbsorbPointer)).any(
          (widget) => widget.absorbing,
        ),
        isTrue,
      );
      expect(
        tester.widgetList<ExcludeFocus>(find.byType(ExcludeFocus)).any(
          (widget) => widget.excluding,
        ),
        isTrue,
      );
      expect(
        tester.widgetList<ExcludeSemantics>(find.byType(ExcludeSemantics)).any(
          (widget) => widget.excluding,
        ),
        isTrue,
      );
      expect(counters.reconciles, 1);
      expect(counters.widgets, 1);
      expect(screen.calls, contains(true));

      // The underlying check is present in the tree but must not receive taps.
      final check = _completeCheck('Secret plans');
      expect(check, findsOneWidget);
      await tester.tap(check, warnIfMissed: false);
      await tester.pumpAndSettle();
      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(row.status, 'NEEDS-ACTION');
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
    });

    r9TestWidgets('wrong PIN stays locked; correct PIN unlocks and passes taps', (
      tester,
    ) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      final todoId = await seedTodo(
        db,
        summary: 'Secret plans',
        dueDate: DateTime.now(),
      );
      await tester.pumpAndSettle();

      await _unlockWithPin(tester, '9999');
      expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
      var row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(row.status, 'NEEDS-ACTION');

      final reconcilesBefore = counters.reconciles;
      await _unlockWithPin(tester);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);
      expect(find.byKey(const ValueKey('privacy:startup-cover')), findsNothing);
      expect(counters.reconciles, reconcilesBefore + 1);
      expect(counters.widgets, greaterThanOrEqualTo(2));

      await tester.tap(_completeCheck('Secret plans'));
      await tester.pumpAndSettle();
      row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(row.status, 'COMPLETED');
    });

    r9TestWidgets('biometric button appears only when enabled and available; tap unlocks', (
      tester,
    ) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(biometric: true),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      expect(find.byKey(const ValueKey('privacy:biometric')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('privacy:biometric')));
      await tester.pumpAndSettle();
      expect(biometric.calls, 1);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);
    });

    r9TestWidgets('biometric button is hidden when disabled', (tester) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
      expect(find.byKey(const ValueKey('privacy:biometric')), findsNothing);
    });

    r9TestWidgets('physical keyboard digits, backspace, escape and enter unlock', (
      tester,
    ) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        desktop: true,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);

      // Type wrong digits, clear with Escape, type 1239, backspace, numpad 4, Enter.
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit9);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyEvent(LogicalKeyboardKey.numpad4);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);
    });

    r9TestWidgets('inactive shows app switcher cover; paused locks again', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      await _unlockWithPin(tester);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);

      try {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy:app-switcher-cover')),
          findsOneWidget,
        );
        expect(find.text('Content hidden'), findsOneWidget);
        expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy:app-switcher-cover')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.paused,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy:app-switcher-cover')),
          findsOneWidget,
        );
        expect(await const PrivacyLockStore().isLocked(), isTrue);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('privacy:app-switcher-cover')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      }
    });

    r9TestWidgets('desktop keeps content visible when the window loses focus', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
        );
        expect(find.byKey(const ValueKey('privacy:app-switcher-cover')), findsNothing);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('privacy:app-switcher-cover')), findsNothing);
        expect(find.text('Today'), findsWidgets);
        expect(find.text('To-dos'), findsWidgets);
      } finally {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('deep links and notification taps wait for unlock', () {
    r9TestWidgets('settings deep link applies only after unlock', (tester) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        initialQuery: const {'open': 'settings', 'section': 'tags'},
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);
      expect(find.byType(R9SettingsPage), findsNothing);
      expect(find.text('全部标签'), findsNothing);

      await _unlockWithPin(tester);
      expect(find.byType(R9SettingsPage), findsOneWidget);
      expect(find.text('全部标签'), findsOneWidget);
    });

    r9TestWidgets('L0 quick-add link opens capture only after unlock', (
      tester,
    ) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      await pumpR9App(
        tester,
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        initialQuery: const {'composer': 'todo', 'quickAdd': '1'},
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      expect(find.byType(R9CaptureSurface), findsNothing);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);

      await _unlockWithPin(tester);
      expect(find.byType(R9CaptureSurface), findsOneWidget);
      expect(find.text('快速记录'), findsOneWidget);
    });

    r9TestWidgets('notification tap navigates only after unlock', (tester) async {
      final biometric = _FakeBiometric();
      final screen = _FakeScreenSecurity();
      final counters = _SurfaceCounters();
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: _enabledPrefs(),
        secureStorage: _pinStorage(),
        overrides: _lockOverrides(
          biometric: biometric,
          screen: screen,
          counters: counters,
        ),
      );
      final todoId = await seedTodo(
        db,
        summary: 'Secret plans',
        dueDate: DateTime.now(),
      );
      await tester.pumpAndSettle();
      final tapResponse = NotificationResponse(
        notificationResponseType: NotificationResponseType.selectedNotification,
        id: 17,
        payload: NotificationPayload(
          parentType: 'todo',
          parentId: todoId,
          reminderId: 5,
          kind: NotificationKind.series,
          fireAt: DateTime.now(),
        ).encode(),
      );
      NotificationService().handleResponseForTest(tapResponse);
      await tester.pump();
      await tester.pump();
      expect(find.byType(TodoPage), findsNothing);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsOneWidget);

      await _unlockWithPin(tester);
      expect(find.byKey(const ValueKey('privacy:lock-screen')), findsNothing);
      expect(find.byType(R9DetailPane), findsOneWidget);
      expect(find.text('Secret plans'), findsOneWidget);
    });
  });

  group('privacy settings flow', () {
    r9TestWidgets('Me hub entry shows status and opens the privacy section', (
      tester,
    ) async {
      await pumpR9App(tester, locale: const Locale('en'));
      await tester.tap(find.text('Me'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Privacy lock'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Privacy lock'), findsOneWidget);
      expect(find.text('Off'), findsWidgets);

      await tester.tap(find.text('Privacy lock'));
      await tester.pumpAndSettle();
      expect(find.byType(R9SettingsPage), findsOneWidget);
      expect(find.byKey(const ValueKey('privacy:lock-toggle')), findsOneWidget);
    });

    r9TestWidgets(
      'enable validates PIN, enables biometrics, changes PIN and disables after verify',
      (tester) async {
        final biometric = _FakeBiometric();
        final screen = _FakeScreenSecurity();
        final counters = _SurfaceCounters();
        await pumpR9App(
          tester,
          desktop: true,
          locale: const Locale('en'),
          preferences: const {'app_locale': 'en'},
          initialQuery: const {'open': 'settings', 'section': 'privacy'},
          overrides: _lockOverrides(
            biometric: biometric,
            screen: screen,
            counters: counters,
          ),
        );
        expect(find.byType(R9SettingsPage), findsOneWidget);
        final toggle = find.byKey(const ValueKey('privacy:lock-toggle'));
        expect(toggle, findsOneWidget);
        expect(find.byKey(const ValueKey('privacy:biometric-toggle')), findsNothing);

        // Open the PIN setup dialog and exercise validation.
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(find.text('Set PIN'), findsOneWidget);
        await _submitPinDialog(tester, next: '12', confirm: '12');
        expect(find.text('PIN must be 4–8 digits'), findsOneWidget);
        await _submitPinDialog(tester, next: '1234', confirm: '9999');
        expect(find.text('PINs do not match'), findsOneWidget);
        await _submitPinDialog(tester, next: '1234', confirm: '1234');

        // Optional biometric prompt.
        expect(find.text('Enable biometric unlock?'), findsOneWidget);
        await tester.tap(find.text('Enable'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(R9SettingsPage)),
        );
        var lock = container.read(privacyLockProvider);
        expect(lock.enabled, isTrue);
        expect(lock.locked, isFalse);
        expect(lock.biometricEnabled, isTrue);
        expect(counters.reconciles, 1);
        expect(counters.widgets, 1);
        expect(screen.calls, contains(true));
        final stored = await const FlutterSecureStorage().read(
          key: kPrivacyPinHashKey,
        );
        expect(stored, isNotNull);
        expect(stored, isNot('1234'));
        expect(stored!, startsWith('pbkdf2-sha256\$$_iterations\$'));
        expect(find.byKey(const ValueKey('privacy:change-pin')), findsOneWidget);
        expect(find.byKey(const ValueKey('privacy:disable-lock')), findsOneWidget);

        // Toggle biometrics off and on again.
        await tester.tap(
          find.byKey(const ValueKey('privacy:biometric-toggle')),
        );
        await tester.pumpAndSettle();
        expect(container.read(privacyLockProvider).biometricEnabled, isFalse);
        await tester.tap(
          find.byKey(const ValueKey('privacy:biometric-toggle')),
        );
        await tester.pumpAndSettle();
        expect(container.read(privacyLockProvider).biometricEnabled, isTrue);

        // Change PIN: wrong current PIN is rejected.
        await tester.tap(find.byKey(const ValueKey('privacy:change-pin')));
        await tester.pumpAndSettle();
        expect(find.text('Change PIN'), findsWidgets);
        await _submitPinDialog(
          tester,
          current: '0000',
          next: '5678',
          confirm: '5678',
          currentKey: const ValueKey('privacy:pin-old'),
        );
        expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
        expect(await const PrivacyLockStore().verifyPin('1234'), isTrue);

        // Correct current PIN updates the stored hash.
        await tester.tap(find.byKey(const ValueKey('privacy:change-pin')));
        await tester.pumpAndSettle();
        await _submitPinDialog(
          tester,
          current: '1234',
          next: '5678',
          confirm: '5678',
          currentKey: const ValueKey('privacy:pin-old'),
        );
        expect(find.text('PIN updated'), findsOneWidget);
        expect(await const PrivacyLockStore().verifyPin('1234'), isFalse);
        expect(await const PrivacyLockStore().verifyPin('5678'), isTrue);

        // Disable: wrong PIN rejected, correct PIN clears everything.
        await tester.tap(find.byKey(const ValueKey('privacy:disable-lock')));
        await tester.pumpAndSettle();
        expect(find.text('Verify PIN'), findsOneWidget);
        await _submitPinDialog(tester, current: '1234');
        expect(find.text('Incorrect PIN. Try again.'), findsOneWidget);
        expect(container.read(privacyLockProvider).enabled, isTrue);

        final widgetsBefore = counters.widgets;
        await tester.tap(find.byKey(const ValueKey('privacy:disable-lock')));
        await tester.pumpAndSettle();
        await _submitPinDialog(tester, current: '5678');
        lock = container.read(privacyLockProvider);
        expect(lock.enabled, isFalse);
        expect(lock.locked, isFalse);
        expect(lock.biometricEnabled, isFalse);
        expect(counters.widgets, widgetsBefore + 1);
        expect(screen.calls.last, isFalse);
        expect(await const PrivacyLockStore().isEnabled(), isFalse);
        expect(await const PrivacyLockStore().hasPin(), isFalse);
        expect(find.text('Privacy lock turned off'), findsOneWidget);
        expect(find.byKey(const ValueKey('privacy:change-pin')), findsNothing);
      },
    );
  });

  group('notification masking', () {
    test('loadNotificationStrings masks title and body when locked', () async {
      final masked = await loadNotificationStrings(
        locale: const Locale('en'),
        maskContent: true,
      );
      expect(masked.eventReminderTitle, 'DaySpark reminder');
      expect(masked.todoReminderTitle, 'DaySpark reminder');
      expect(masked.todoReminderBody, 'You have a reminder. Unlock to view.');
      expect(masked.snoozedReminder, 'Snoozed reminder');
      expect(masked.alarmStopButton, isNotEmpty);

      final raw = await loadNotificationStrings(locale: const Locale('en'));
      expect(raw.todoReminderTitle, 'Task Reminder');
      expect(raw.todoReminderBody, 'Task due soon');
    });

    test('reconciler schedules masked copy but keeps payload identity', () async {
      SharedPreferences.setMockInitialValues({
        appLocalePrefKey: 'en',
        privacyLockEnabledPrefKey: true,
      });
      final db = createTestDatabase();
      addTearDown(db.close);
      final calendarId = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Test'));
      final todoId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: calendarId,
              summary: 'Top secret plans',
              dueDate: Value(DateTime(2026, 6, 10, 9)),
            ),
          );
      final reminderId = await RecordScope.run(
        db,
        (tx) => ReminderWriter.add(
          db,
          tx,
          parentType: 'todo',
          parentId: todoId,
          triggerTime: DateTime(2026, 6, 10, 8),
        ),
      );
      final os = FakeNotificationOs();
      final reconciler = ReminderReconciler(
        db: db,
        notifications: os,
        clock: () => DateTime(2026, 6, 1, 12),
      );

      await reconciler.reconcileAll();
      final entries = os.pendingEntries;
      expect(entries, hasLength(1));
      final locked = entries.single;
      expect(locked.title, 'DaySpark reminder');
      expect(locked.body, 'You have a reminder. Unlock to view.');
      expect(locked.title.contains('Top secret'), isFalse);
      expect(locked.body.contains('Top secret'), isFalse);
      final payload = locked.payload;
      expect(payload, isNotNull);
      expect(payload!.parentType, 'todo');
      expect(payload.parentId, todoId);
      expect(payload.reminderId, reminderId);
      expect(payload.kind, NotificationKind.series);

      // Unlocking restores the raw reminder copy on the next reconcile.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(privacyLockEnabledPrefKey, false);
      await reconciler.reconcileAll();
      final unlocked = os.pendingEntries.single;
      expect(unlocked.title, 'Task Reminder');
      expect(unlocked.body, 'Task due soon');
      expect(unlocked.payload?.reminderId, reminderId);
    });

    test('background snooze masks title/body and preserves payload', () async {
      SharedPreferences.setMockInitialValues({
        appLocalePrefKey: 'en',
        privacyLockEnabledPrefKey: true,
      });
      final now = DateTime(2026, 6, 1, 12);
      final payload = NotificationPayload(
        parentType: 'todo',
        parentId: 3,
        reminderId: 7,
        occurrenceId: 'v2:DATE:2026-06-01',
        kind: NotificationKind.series,
        fireAt: DateTime(2026, 6, 1, 11),
      ).encode();
      final response = NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        id: 17,
        actionId: NotificationActions.snooze,
        payload: payload,
      );
      BackgroundSnooze? delivered;
      await NotificationService.handleBackgroundResponse(
        response,
        clock: () => now,
        resolveParent: (_) async =>
            const BackgroundParent(allowed: true, title: 'Top secret plans'),
        deliver: (snooze) async => delivered = snooze,
      );
      final snooze = delivered!;
      expect(snooze.id, snoozeSlotId(7));
      expect(snooze.title, 'DaySpark reminder');
      expect(snooze.body, 'You have a reminder. Unlock to view.');
      expect(snooze.title.contains('Top secret'), isFalse);
      expect(snooze.payload.parentType, 'todo');
      expect(snooze.payload.parentId, 3);
      expect(snooze.payload.reminderId, 7);
      expect(snooze.payload.occurrenceId, 'v2:DATE:2026-06-01');
      expect(snooze.payload.kind, NotificationKind.snooze);
      expect(snooze.payload.fireAt, now.add(const Duration(hours: 1)));
    });
  });

  group('widget locked placeholder', () {
    testWidgets('locked snapshot hides content and unlock rewrites it', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('home_widget');
      const commandChannel = MethodChannel('com.dayspark.app/widget_commands');
      final store = <String, Object?>{};
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map).cast<String, dynamic>();
        switch (call.method) {
          case 'getWidgetData':
            return store[args['id'] as String];
          case 'saveWidgetData':
            store[args['id'] as String] = args['data'];
            return true;
          case 'updateWidget':
          case 'setAppGroupId':
            return true;
          default:
            return null;
        }
      });
      messenger.setMockMethodCallHandler(commandChannel, (call) async {
        switch (call.method) {
          case 'getPendingCommands':
            return <Map<String, String>>[];
          case 'hasWidgets':
            return true;
          default:
            return true;
        }
      });
      final db = createTestDatabase();
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(commandChannel, null);
        await db.close();
      });
      SharedPreferences.setMockInitialValues({
        appLocalePrefKey: 'en',
        privacyLockEnabledPrefKey: true,
        privacyLockLockedPrefKey: true,
      });
      await db.into(db.calendars).insert(
        CalendarsCompanion.insert(name: 'Personal'),
      );
      await seedTodo(
        db,
        summary: 'Top secret plans',
        dueDate: DateTime(2026, 6, 10, 9),
      );

      try {
        await HomeWidgetService.updateWidget(
          db,
          now: DateTime(2026, 6, 10, 10),
        );
        final lockedRaw = store[HomeWidgetService.snapshotKey] as String;
        final locked = jsonDecode(lockedRaw) as Map<String, dynamic>;
        expect(locked['version'], 6);
        expect(locked['locked'], isTrue);
        expect(lockedRaw.contains('Top secret plans'), isFalse);
        expect((locked['action'] as Map)['timeline'], isEmpty);
        expect((locked['todos'] as Map)['today']['items'], isEmpty);
        expect((locked['month'] as Map)['days'], isEmpty);
        expect((locked['ui'] as Map)['locked'], 'Locked');
        expect((locked['ui'] as Map)['lockedHint'], 'Open the app to unlock');

        // Unlocking rewrites a normal snapshot with record content.
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(privacyLockLockedPrefKey, false);
        await HomeWidgetService.updateWidget(
          db,
          now: DateTime(2026, 6, 10, 10),
        );
        final unlockedRaw = store[HomeWidgetService.snapshotKey] as String;
        final unlocked = jsonDecode(unlockedRaw) as Map<String, dynamic>;
        expect(unlocked['version'], 6);
        expect(unlocked.containsKey('locked'), isFalse);
        expect(unlockedRaw.contains('Top secret plans'), isTrue);
        expect((unlocked['ui'] as Map)['locked'], 'Locked');

        // Locking again restores the content-free placeholder.
        await prefs.setBool(privacyLockLockedPrefKey, true);
        await HomeWidgetService.updateWidget(
          db,
          now: DateTime(2026, 6, 10, 10),
        );
        final relockedRaw = store[HomeWidgetService.snapshotKey] as String;
        expect(relockedRaw.contains('Top secret plans'), isFalse);
        expect(
          (jsonDecode(relockedRaw) as Map<String, dynamic>)['locked'],
          isTrue,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('locked widget refresh skips queued commands without mutating db', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('home_widget');
      const commandChannel = MethodChannel('com.dayspark.app/widget_commands');
      final store = <String, Object?>{
        HomeWidgetService.snapshotKey: jsonEncode({
          'version': 2,
          'pendingTaps': [
            {
              'todoId': 1,
              'action': 'complete',
              'at': DateTime.utc(2026, 6, 10, 9).toIso8601String(),
            },
          ],
        }),
      };
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map).cast<String, dynamic>();
        switch (call.method) {
          case 'getWidgetData':
            return store[args['id'] as String];
          case 'saveWidgetData':
            store[args['id'] as String] = args['data'];
            return true;
          case 'updateWidget':
          case 'setAppGroupId':
            return true;
          default:
            return null;
        }
      });
      messenger.setMockMethodCallHandler(commandChannel, (call) async {
        if (call.method == 'hasWidgets') return true;
        return null;
      });
      final db = createTestDatabase();
      addTearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(commandChannel, null);
        await db.close();
      });
      SharedPreferences.setMockInitialValues({
        appLocalePrefKey: 'en',
        privacyLockEnabledPrefKey: true,
        privacyLockLockedPrefKey: true,
      });
      await db.into(db.calendars).insert(
        CalendarsCompanion.insert(name: 'Personal'),
      );
      final todoId = await seedTodo(
        db,
        summary: 'Queued secret todo',
        dueDate: DateTime(2026, 6, 10, 9),
      );
      final transport = InMemoryWidgetCommandTransport()
        ..pushCommand(
          WidgetCommand(
            commandId: 'cmd_locked_1',
            action: 'complete',
            target: 'todo',
            todoId: todoId,
            at: DateTime.utc(2026, 6, 10, 9, 30),
          ),
        );
      var toggleCalls = 0;

      try {
        await HomeWidgetService.updateWidget(
          db,
          now: DateTime(2026, 6, 10, 10),
          commandTransport: transport,
          toggleTodo: ({required id, required isCompleted, occurrenceId}) async {
            toggleCalls++;
          },
        );

        expect(toggleCalls, 0);
        expect(transport.storage.containsKey('cmd_locked_1'), isTrue);
        final decoded =
            jsonDecode(store[HomeWidgetService.snapshotKey] as String)
                as Map<String, dynamic>;
        expect(decoded['locked'], isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('tray add_desktop_widget lock guard', () {
    test('wakes main window instead of adding widget when locked or unresolved', () async {
      final shell = _RecordingDesktopShell();
      var added = 0;

      await handleTrayAddDesktopWidget(
        lock: const PrivacyLockState(initialized: false),
        desktopShell: shell,
        addInstance: () async => added++,
      );
      expect(shell.showMainCalls, 1);
      expect(added, 0);

      await handleTrayAddDesktopWidget(
        lock: const PrivacyLockState(
          initialized: true,
          enabled: true,
          locked: true,
        ),
        desktopShell: shell,
        addInstance: () async => added++,
      );
      expect(shell.showMainCalls, 2);
      expect(added, 0);

      await handleTrayAddDesktopWidget(
        lock: const PrivacyLockState(
          initialized: true,
          enabled: true,
          locked: false,
        ),
        desktopShell: shell,
        addInstance: () async => added++,
      );
      expect(shell.showMainCalls, 2);
      expect(added, 1);
    });
  });
}

class _RecordingDesktopShell extends NoopDesktopShellService {
  int showMainCalls = 0;

  @override
  Future<void> showMainWindow() async {
    showMainCalls++;
  }
}
