import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/core/router/app_router.dart';
import 'package:dayspark/ui/r9/format.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('default reminder time applies to new quick-add todos', (
    tester,
  ) async {
    final tomorrow = r9Day(DateTime.now()).add(const Duration(days: 1));
    final iso =
        '${tomorrow.year.toString().padLeft(4, '0')}-'
        '${tomorrow.month.toString().padLeft(2, '0')}-'
        '${tomorrow.day.toString().padLeft(2, '0')}';
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: {'default_reminder_minutes': 9 * 60},
      initialQuery: quickAddInitialQuery(
        Uri.parse('dayspark://quick-add?date=$iso').queryParameters,
      ),
    );
    await tester.enterText(find.byType(TextField).first, 'Pay rent');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final reminders = await db.select(db.reminders).get();
    expect(reminders, hasLength(1));
    expect(
      reminders.single.triggerTime,
      DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 9),
    );
  });

  r9TestWidgets(
    'todo settings exposes auto-complete parent and default reminder',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: const {'open': 'settings', 'section': 'todo'},
      );
      await tester.pumpAndSettle();
      final toggle = find.byKey(
        const ValueKey('settings:auto-complete-parent'),
      );
      await tester.ensureVisible(toggle);
      expect(toggle, findsOneWidget);
      final reminder = find.byKey(const ValueKey('settings:default-reminder'));
      await tester.ensureVisible(reminder);
      expect(reminder, findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
    },
  );
}
