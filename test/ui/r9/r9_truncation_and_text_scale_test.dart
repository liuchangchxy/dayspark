import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:dayspark/ui/r9/primitives.dart';

import '../../support/fake_notification_os.dart';
import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets(
    'diagnostics fields wrap full values on narrow 1.6x Chinese screen',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final os = FakeNotificationOs();
        final db = await pumpR9App(
          tester,
          locale: const Locale('zh'),
          initialQuery: const {'open': 'settings', 'section': 'notifications'},
          overrides: [notificationServiceProvider.overrideWithValue(os)],
        );
        await tester.pumpAndSettle();

        final todoId = await seedTodo(
          db,
          summary: 'Standup',
          dueDate: DateTime(2026, 12, 26, 9),
        );
        await db.into(db.reminders).insert(
              RemindersCompanion.insert(
                parentType: 'todo',
                parentId: todoId,
                triggerTime: DateTime.now().add(const Duration(days: 1)),
              ),
            );

        final entry = find.byKey(
          const ValueKey('settings:reminder-diagnostics'),
        );
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final pendingField = tester.widget<R9Field>(
          find.ancestor(
            of: find.textContaining('系统已排'),
            matching: find.byType(R9Field),
          ),
        );
        expect(pendingField.wrapValue, isTrue);

        final textWidget = tester.widget<Text>(find.textContaining('系统已排'));
        expect(textWidget.softWrap, isTrue);
        expect(textWidget.maxLines, isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  r9TestWidgets(
    'notification settings next-ring field wraps on narrow 1.6x screen',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final os = FakeNotificationOs();
        final db = await pumpR9App(
          tester,
          locale: const Locale('zh'),
          initialQuery: const {'open': 'settings', 'section': 'notifications'},
          overrides: [notificationServiceProvider.overrideWithValue(os)],
        );
        final todoId = await seedTodo(
          db,
          summary: 'Standup',
          dueDate: DateTime(2026, 12, 26, 9),
        );
        await db.into(db.reminders).insert(
              RemindersCompanion.insert(
                parentType: 'todo',
                parentId: todoId,
                triggerTime: DateTime.now().add(const Duration(days: 1)),
              ),
            );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final nextRingField = tester.widget<R9Field>(
          find
              .descendant(
                of: find.byKey(const ValueKey('settings:next-ring')),
                matching: find.byType(R9Field),
              )
              .first,
        );
        expect(nextRingField.wrapValue, isTrue);
        final summaryText = tester.widget<Text>(
          find
              .descendant(
                of: find.byKey(const ValueKey('settings:next-ring')),
                matching: find.byType(Text),
              )
              .at(1),
        );
        expect(summaryText.maxLines, isNull);
        expect(summaryText.softWrap, isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  for (final locale in [const Locale('zh'), const Locale('en')]) {
    r9TestWidgets(
      'calendar topbar scales down instead of ellipsising at 1.6x (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await pumpR9App(
          tester,
          locale: locale,
          initialQuery: const {'tab': '1'},
        );
        await tester.pumpAndSettle();

        // Mobile 1.6x English must be free of bottom nav / planning strip /
        // capture bar overflows while the header itself scales down.
        expect(tester.takeException(), isNull);
        final fitted = find.ancestor(
          of: find.byType(Text),
          matching: find.byType(FittedBox),
        );
        expect(fitted, findsWidgets);
        final headerText = tester.widget<Text>(
          find.descendant(
            of: fitted.first,
            matching: find.byType(Text),
          ),
        );
        expect(headerText.overflow, isNot(TextOverflow.ellipsis));
      },
    );
  }

  Future<void> pumpEnglish16Phone(
    WidgetTester tester,
    Map<String, String> query,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpR9App(tester, locale: const Locale('en'), initialQuery: query);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('1.6x English phone dock scales labels instead of overflowing', (
    tester,
  ) async {
    await pumpEnglish16Phone(tester, const {});
    expect(tester.takeException(), isNull);
    for (final name in ['today', 'todo', 'calendar', 'me']) {
      final item = find.byKey(ValueKey('r9-dock-$name'));
      expect(item, findsOneWidget);
      final label = tester.widget<Text>(
        find.descendant(of: item, matching: find.byType(Text)),
      );
      expect(label.maxLines, 1);
      expect(
        find.descendant(of: item, matching: find.byType(FittedBox)),
        findsOneWidget,
      );
    }
  });

  for (final mode in ['week', 'day']) {
    r9TestWidgets(
      '1.6x English phone calendar $mode planning bar and composer bar fit',
      (tester) async {
        await pumpEnglish16Phone(tester, {'tab': '1', 'calview': mode});
        expect(tester.takeException(), isNull);
        expect(find.text('Open to schedule'), findsWidgets);
        expect(find.text('Creates an event'), findsOneWidget);
        if (mode == 'day') {
          expect(
            find.text('Pick one from the unscheduled list'),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('mobile-new-time-slot')),
            findsOneWidget,
          );
        } else {
          expect(find.text('Open to schedule'), findsWidgets);
        }
        final bar = tester.widget<Text>(
          find.text('Creates an event').first,
        );
        expect(bar.maxLines, 1);
        expect(bar.overflow, TextOverflow.ellipsis);
      },
    );
  }
}
