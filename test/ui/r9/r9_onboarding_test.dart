import 'package:dayspark/domain/providers/onboarding_provider.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

void main() {
  group('first-run onboarding (R12 B3.5)', () {
    r9TestWidgets('first launch walks three pages and persists seen', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        desktop: true,
        preferences: {kOnboardingSeenPrefKey: false},
      );
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsOneWidget);
      expect(find.text('今天，一眼看清'), findsOneWidget);
      expect(find.text('第 1 页，共 3 页'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding:next')));
      await tester.pumpAndSettle();
      expect(find.text('随时记下一件事'), findsOneWidget);
      expect(find.text('第 2 页，共 3 页'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding:next')));
      await tester.pumpAndSettle();
      expect(find.text('数据在你手里'), findsOneWidget);
      expect(find.text('开始使用'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding:next')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kOnboardingSeenPrefKey), isTrue);
    });

    r9TestWidgets('skip dismisses immediately and persists', (tester) async {
      await pumpR9App(
        tester,
        preferences: {kOnboardingSeenPrefKey: false},
      );
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding:skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kOnboardingSeenPrefKey), isTrue);
    });

    r9TestWidgets('seen installs never see the guide', (tester) async {
      await pumpR9App(tester, desktop: true);
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);
    });

    r9TestWidgets('guide waits behind an open composer deep link', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        preferences: {kOnboardingSeenPrefKey: false},
        initialQuery: const {'composer': 'todo'},
      );
      // The composer owns the screen; the guide is not stacked on top of it.
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);

      // Closing the composer reveals the guide without relaunching.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsOneWidget);
    });

    r9TestWidgets('General settings can replay the guide', (tester) async {
      final db = await pumpR9App(tester, locale: const Locale('en'));
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);

      await updateR9Query(
        tester,
        db,
        const {'open': 'settings', 'section': 'general'},
        locale: const Locale('en'),
      );
      final replay = find.byKey(const ValueKey('settings:replay-onboarding'));
      await tester.ensureVisible(replay);
      await tester.pumpAndSettle();
      await tester.tap(replay);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('onboarding:overlay')), findsOneWidget);
      expect(find.text('Today at a glance'), findsOneWidget);
      expect(find.byType(R9AppShell), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('onboarding:skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('onboarding:overlay')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kOnboardingSeenPrefKey), isTrue);
    });
  });
}
