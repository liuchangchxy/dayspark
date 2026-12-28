import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminder_diagnostics_provider.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/infrastructure/platform/notification_gateway.dart';

import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets(
    'diagnostics compares planner and platform and shows reconcile',
    (tester) async {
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

        final entry = find.byKey(
          const ValueKey('settings:reminder-diagnostics'),
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();

        final summary = find.byKey(const ValueKey('diagnostics:summary'));
        expect(summary, findsOneWidget);
        expect(find.textContaining('0 planned'), findsOneWidget);
        expect(find.byKey(const ValueKey('diagnostics:horizon')), findsOneWidget);
        expect(find.text('Scheduled through'), findsOneWidget);
        expect(find.byKey(const ValueKey('diagnostics:delivery')), findsOneWidget);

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
        await tester.tap(find.byKey(const ValueKey('diagnostics:refresh')));
        await tester.pumpAndSettle();
        expect(find.textContaining('1 planned'), findsOneWidget);
        final horizon = find.byKey(const ValueKey('diagnostics:horizon'));
        expect(
          find.descendant(
            of: horizon,
            matching: find.textContaining(
              '${fireAt.year}-${fireAt.month.toString().padLeft(2, '0')}-',
            ),
          ),
          findsOneWidget,
        );

        final last = find.byKey(const ValueKey('diagnostics:last-reconcile'));
        expect(last, findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  r9TestWidgets(
    'diagnostics refreshes on resume and distinguishes planned vs deliverable',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final os = FakeNotificationOs()
          ..permission = R9NotificationPermission.granted;
        await pumpR9App(
          tester,
          locale: const Locale('en'),
          initialQuery: const {'open': 'settings', 'section': 'notifications'},
          overrides: [notificationServiceProvider.overrideWithValue(os)],
        );
        await tester.pumpAndSettle();

        final entry = find.byKey(
          const ValueKey('settings:reminder-diagnostics'),
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();

        final delivery = find.byKey(const ValueKey('diagnostics:delivery'));
        expect(
          find.descendant(of: delivery, matching: find.text('Deliverable')),
          findsNWidgets(2),
        );

        // Revoke permission while backgrounded and resume.
        os.permission = R9NotificationPermission.notGranted;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.paused,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: delivery,
            matching: find.text('Not deliverable (permission denied)'),
          ),
          findsOneWidget,
        );

        // Restore permission, disable exact alarms, resume.
        os.permission = R9NotificationPermission.granted;
        os.exactAlarms = false;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.paused,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.hidden,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: delivery,
            matching: find.text('Degraded (exact alarms off, may be delayed)'),
          ),
          findsOneWidget,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  r9TestWidgets(
    'diagnostics marks notification channel disabled as not deliverable',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final os = FakeNotificationOs()
          ..permission = R9NotificationPermission.granted;
        await pumpR9App(
          tester,
          locale: const Locale('zh'),
          initialQuery: const {'open': 'settings', 'section': 'notifications'},
          overrides: [
            notificationServiceProvider.overrideWithValue(os),
            reminderChannelEnabledProvider.overrideWith((ref) async => false),
          ],
        );
        await tester.pumpAndSettle();

        final entry = find.byKey(
          const ValueKey('settings:reminder-diagnostics'),
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();

        final delivery = find.byKey(const ValueKey('diagnostics:delivery'));
        expect(
          find.descendant(
            of: delivery,
            matching: find.text('不可送达（通知渠道已关闭）'),
          ),
          findsOneWidget,
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
