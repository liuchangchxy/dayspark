import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';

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
}
