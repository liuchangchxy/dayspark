import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/infrastructure/platform/app_settings_opener.dart';
import 'package:dayspark/infrastructure/platform/notification_gateway.dart';
import 'package:dayspark/ui/r9/shell.dart';

import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

final class _FakeAppSettingsOpener implements AppSettingsOpener {
  int calls = 0;
  bool answer = true;

  @override
  Future<bool> openNotificationSettings() async {
    calls++;
    return answer;
  }
}

void main() {
  r9TestWidgets('rationale precedes the first permission prompt and denial guides recovery',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final os = FakeNotificationOs()
          ..permission = R9NotificationPermission.notGranted;
        final opener = _FakeAppSettingsOpener();
        await pumpR9App(
          tester,
          locale: const Locale('en'),
          initialQuery: const {'open': 'settings', 'section': 'notifications'},
          overrides: [
            notificationServiceProvider.overrideWithValue(os),
            appSettingsOpenerProvider.overrideWithValue(opener),
          ],
        );
        await tester.pumpAndSettle();

        final request = find.byKey(
          const ValueKey('settings:request-notification-permission'),
        );
        expect(request, findsOneWidget);
        await tester.ensureVisible(request);
        await tester.tap(request);
        await tester.pumpAndSettle();

        // The explanation comes first; the system prompt has not been called.
        final dialog = find.byKey(
          const ValueKey('notification-rationale:dialog'),
        );
        expect(dialog, findsOneWidget);
        expect(
        find.descendant(of: dialog, matching: find.text('Turn on notifications so reminders arrive')),
        findsOneWidget,
      );
        expect(os.requestPermissionCalls, 0);

        // Cancel does not ask the OS and keeps the button available.
        await tester.tap(
          find.byKey(const ValueKey('notification-rationale:cancel')),
        );
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(os.requestPermissionCalls, 0);

        // Allow asks the OS once; the fake keeps denying, so recovery shows.
        await tester.tap(request);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('notification-rationale:allow')),
        );
        await tester.pumpAndSettle();
        expect(os.requestPermissionCalls, 1);

        final openSettings = find.byKey(
          const ValueKey('settings:open-system-settings'),
        );
        expect(openSettings, findsOneWidget);
        expect(find.textContaining('Notifications are denied'), findsOneWidget);
        await tester.ensureVisible(openSettings);
        await tester.tap(openSettings);
        await tester.pumpAndSettle();
        expect(opener.calls, 1);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  r9TestWidgets('notification page summarizes the next ring and its count', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final os = FakeNotificationOs();
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: const {'open': 'settings', 'section': 'notifications'},
        overrides: [notificationServiceProvider.overrideWithValue(os)],
      );
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('settings:next-ring'));
      await tester.ensureVisible(card);
      expect(find.textContaining('Nothing scheduled yet'), findsOneWidget);

      final todoId = await seedTodo(
        db,
        summary: 'Standup',
        dueDate: DateTime(2026, 12, 26, 9),
      );
      final fireAt = DateTime.now().add(const Duration(days: 1));
      await db
          .into(db.reminders)
          .insert(
            RemindersCompanion.insert(
              parentType: 'todo',
              parentId: todoId,
              triggerTime: fireAt,
            ),
          );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      container.invalidate(reminderSummaryProvider);
      await tester.pumpAndSettle();

      final label =
          '${fireAt.year}-${fireAt.month.toString().padLeft(2, '0')}-'
          '${fireAt.day.toString().padLeft(2, '0')} '
          '${fireAt.hour.toString().padLeft(2, '0')}:${fireAt.minute.toString().padLeft(2, '0')}';
      expect(find.textContaining('Next $label'), findsOneWidget);
      expect(find.textContaining('1 reminder'), findsOneWidget);
      // §43: the horizon says how far the current schedule reaches.
      final horizon = find.byKey(
        const ValueKey('settings:next-ring-horizon'),
      );
      expect(horizon, findsOneWidget);
      expect(
        find.descendant(of: horizon, matching: find.text(label)),
        findsOneWidget,
      );
      expect(find.text('Scheduled through'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
