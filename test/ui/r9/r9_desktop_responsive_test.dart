import 'package:dayspark/core/security/biometric_authenticator.dart';
import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/core/security/privacy_screen_security.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:dayspark/ui/r9/format.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/ai_proposal.dart';
import 'package:dayspark/ui/r9/pages/search_page.dart';
import 'package:dayspark/ui/r9/pages/settings/settings_common.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets(
    'narrow desktop top bar hides clock, uses 34px icons and never overflows',
    (tester) async {
      await pumpR9App(tester, locale: const Locale('en'), desktop: true);
      tester.view.physicalSize = const Size(1060, 720);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      final clockText = r9Clock(container.read(r9ClockProvider));
      expect(find.text(clockText), findsNothing);
      expect(find.byKey(const ValueKey('r9-avatar-menu')), findsNothing);
      expect(find.byKey(const ValueKey('r9-sync-pill')), findsOneWidget);
      final settingsBtn = tester.widget<R9IconButton>(
        find.byKey(const ValueKey('r9-settings-button')),
      );
      expect(settingsBtn.size, 34);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    '720p desktop Settings scrolls left rail without overflow and scrollbar spans right pane',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        initialQuery: const {'open': 'settings'},
      );
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Verify the right-pane Scrollbar stretches all the way to the window edge.
      final settingsScrollbar = find.descendant(
        of: find.byType(R9SettingsScroll),
        matching: find.byType(Scrollbar),
      );
      expect(settingsScrollbar, findsOneWidget);
      expect(
        tester.getRect(settingsScrollbar).right,
        closeTo(1280.0, 1.0),
      );
      // Left rail stays scrollable and keeps Back to workspace visible.
      expect(find.text('Back to workspace'), findsOneWidget);
    },
  );

  r9TestWidgets('desktop Stats renders 5 metric cards in one row on wide screen', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings', 'section': 'stats'},
    );
    await tester.pumpAndSettle();

    expect(find.byType(R9StatsPage), findsOneWidget);
    final keys = [
      'stats:completed',
      'stats:due',
      'stats:rate',
      'stats:effort',
      'stats:overdue',
    ];
    final firstTop = tester.getRect(find.byKey(ValueKey(keys.first))).top;
    for (final key in keys) {
      expect(
        tester.getRect(find.byKey(ValueKey(key))).top,
        closeTo(firstTop, 1.0),
        reason: '$key should sit in the same row as the first card',
      );
    }
    final scrollbar = find.descendant(
      of: find.byType(R9StatsPage),
      matching: find.byType(Scrollbar),
    );
    expect(tester.getRect(scrollbar).right, closeTo(1440.0, 1.0));
  });

  r9TestWidgets(
    'desktop AI aligns mode bar with proposal body and renders undone status',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        initialQuery: const {'open': 'ai'},
      );
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AiPage)),
      );
      container.read(r9AiProposalsProvider.notifier).add(
        R9ProposalRecord(
          id: 'p-undone',
          at: DateTime(2026, 12, 30, 9),
          query: 'Undone sample',
          applied: true,
          undone: true,
          items: [
            R9ProposalItem(
              kind: R9ProposalKind.todo,
              kindLabel: 'To-do',
              calendarId: 1,
              text: 'Sample task',
              status: R9ProposalStatus.revoked,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final segFinder = find.ancestor(
        of: find.text('Proposals'),
        matching: find.byWidgetPredicate(
          (w) => w.runtimeType.toString().startsWith('R9Segmented'),
        ),
      );
      final modeBarLeft = tester.getRect(segFinder.first).left;
      final headingLeft = tester.getRect(find.text('AI assistant').last).left;
      expect(modeBarLeft, closeTo(headingLeft, 1.0));

      final scrollbar = find.descendant(
        of: find.byType(R9AiPage),
        matching: find.byType(Scrollbar),
      );
      expect(tester.getRect(scrollbar).right, closeTo(1920.0, 1.0));

      expect(find.text('Applied'), findsNothing);
      expect(find.text('Undone'), findsWidgets);
    },
  );

  r9TestWidgets('desktop search overlay fits inside 720p viewport', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'search'},
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpAndSettle();
    expect(find.byType(R9SearchPage), findsOneWidget);
    final panelContainer = find.descendant(
      of: find.byType(R9SearchPage),
      matching: find.byType(ConstrainedBox),
    );
    var checked = false;
    for (final element in panelContainer.evaluate()) {
      final widget = element.widget as ConstrainedBox;
      if (widget.constraints.maxWidth == 660.0) {
        final rect = tester.getRect(find.byWidget(widget));
        expect(rect.bottom, lessThanOrEqualTo(720.0));
        checked = true;
        break;
      }
    }
    expect(checked, isTrue);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    'showR9Sheet desktop dialog uses 560 width and r9Confirm scrolls on short screens',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextButton(
                    onPressed: () => showR9Sheet<void>(
                      context,
                      desktopDialog: true,
                      builder: (_) => const SizedBox(
                        width: double.infinity,
                        height: 200,
                        child: Text('Wide sheet'),
                      ),
                    ),
                    child: const Text('Open sheet'),
                  ),
                  TextButton(
                    onPressed: () => r9Confirm(
                      context,
                      title: 'Confirm',
                      body: List.filled(80, 'Long paragraph line.').join(' '),
                      confirmLabel: 'OK',
                    ),
                    child: const Text('Open confirm'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open sheet'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('Wide sheet')).width, closeTo(560.0, 1.0));
      Navigator.of(tester.element(find.text('Wide sheet'))).pop();
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(1280, 320);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open confirm'));
      await tester.pumpAndSettle();
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'switching away from AI sub-page clears overlayStack so Esc closes Settings',
    (tester) async {
      await pumpR9App(tester, locale: const Locale('en'), desktop: true);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      final workspace = container.read(r9WorkspaceProvider.notifier);

      workspace.openOverlay(R9Overlay.ai);
      workspace.openOverlay(
        R9Overlay.settings,
        settingsSection: 'ai',
        pushCurrent: true,
      );
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlayStack, isNotEmpty);

      await tester.tap(find.text('General').first);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlayStack, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);
    },
  );

  r9TestWidgets(
    'notification mark-complete action is blocked while privacy lock is active',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        preferences: const {privacyLockEnabledPrefKey: true},
        secureStorage: {kPrivacyPinHashKey: hashPin('1234', iterations: 200)},
        overrides: [
          privacyLockStoreProvider.overrideWithValue(
            PrivacyLockStore(iterations: 200),
          ),
          biometricAuthenticatorProvider.overrideWithValue(
            const _NoBiometric(),
          ),
          privacyScreenSecurityProvider.overrideWithValue(
            const _NoScreenSecurity(),
          ),
          privacyLockSurfacesProvider.overrideWithValue(
            PrivacyLockSurfaces(
              reconcileNotifications: () async {},
              refreshWidget: () async {},
            ),
          ),
        ],
      );
      final todoId = await seedTodo(db, summary: 'Locked task');
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      expect(container.read(privacyLockProvider).locked, isTrue);

      NotificationService().handleResponseForTest(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: NotificationActions.markComplete,
          payload: NotificationPayload(
            parentType: 'todo',
            parentId: todoId,
          ).encode(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final row = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todoId))).getSingle();
      expect(row.status, isNot('COMPLETED'));
    },
  );
}

class _NoBiometric implements BiometricAuthenticator {
  const _NoBiometric();

  @override
  Future<bool> authenticate({required String reason}) async => false;

  @override
  Future<bool> isAvailable() async => false;
}

class _NoScreenSecurity implements PrivacyScreenSecurity {
  const _NoScreenSecurity();

  @override
  Future<void> setEnabled(bool enabled) async {}
}
