import 'package:dayspark/domain/providers/shortcuts_provider.dart';
import 'package:dayspark/ui/r9/pages/settings/shortcuts_settings.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

Future<void> _openShortcutPage(WidgetTester tester) async {
  await pumpR9App(
    tester,
    locale: const Locale('en'),
    desktop: true,
    initialQuery: const {'open': 'settings', 'section': 'general'},
  );
  final entry = find.byKey(const ValueKey('settings:shortcuts'));
  await tester.scrollUntilVisible(
    entry,
    200,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(entry);
  await tester.pumpAndSettle();
  expect(find.byType(R9ShortcutSettingsPage), findsOneWidget);
}

Future<void> _pressWithControl(
  WidgetTester tester,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  group('shortcut settings page', () {
    r9TestWidgets('opens from General settings and lists the defaults', (
      tester,
    ) async {
      await _openShortcutPage(tester);

      expect(find.text('Keyboard shortcuts'), findsOneWidget);
      expect(find.text('N'), findsOneWidget);
      expect(find.text('E'), findsOneWidget);
      expect(find.text('Ctrl+K'), findsOneWidget);
      expect(find.text('Esc'), findsOneWidget);
      expect(find.byKey(const ValueKey('shortcuts:reset')), findsOneWidget);
    });

    r9TestWidgets('records a new binding, saves it and applies it', (
      tester,
    ) async {
      await _openShortcutPage(tester);

      await tester.tap(
        find.byKey(const ValueKey('shortcuts:binding:newTodo')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey('shortcuts:recording:newTodo')),
        findsOneWidget,
      );

      await _pressWithControl(tester, LogicalKeyboardKey.keyJ);

      expect(
        find.byKey(const ValueKey('shortcuts:recording:newTodo')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shortcuts:binding:newTodo')),
          matching: find.text('Ctrl+J'),
        ),
        findsOneWidget,
      );
      // The provider is the source the shell reads on each key press.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell, skipOffstage: false)),
      );
      expect(
        container.read(shortcutBindingsProvider)[ShortcutAction.newTodo],
        const ShortcutBinding(
          key: LogicalKeyboardKey.keyJ,
          primary: true,
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      final stored = decodeStoredShortcutBindings(
        prefs.getString(kShortcutBindingsPrefKey),
      )!;
      expect(stored['newTodo'], 'primary+0x6a');
    });

    r9TestWidgets('a conflicting combination is rejected with a message', (
      tester,
    ) async {
      await _openShortcutPage(tester);

      await tester.tap(
        find.byKey(const ValueKey('shortcuts:binding:newTodo')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
      await tester.pump();

      expect(find.textContaining('already used by “New event”'), findsOneWidget);
      // The row is still recording and nothing was persisted.
      expect(
        find.byKey(const ValueKey('shortcuts:recording:newTodo')),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kShortcutBindingsPrefKey), isNull);

      // Esc cancels recording and the original N binding is untouched.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(
        find.byKey(const ValueKey('shortcuts:recording:newTodo')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shortcuts:binding:newTodo')),
          matching: find.text('N'),
        ),
        findsOneWidget,
      );
    });

    r9TestWidgets('rejects bare letters for search and keeps the rule clear', (
      tester,
    ) async {
      await _openShortcutPage(tester);

      await tester.tap(
        find.byKey(const ValueKey('shortcuts:binding:search')),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pump();

      expect(find.textContaining('needs a combination with Ctrl or Alt'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('shortcuts:recording:search')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shortcuts:binding:search')),
          matching: find.text('Ctrl+K'),
        ),
        findsOneWidget,
      );
    });

    r9TestWidgets('reset restores defaults and clears stored overrides', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        initialQuery: const {'open': 'settings', 'section': 'general'},
        preferences: {
          kShortcutBindingsPrefKey: '{"search":"primary+0x6a"}',
        },
      );
      final entry = find.byKey(const ValueKey('settings:shortcuts'));
      await tester.scrollUntilVisible(
        entry,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();

      // The stored override was loaded before the page opened.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shortcuts:binding:search')),
          matching: find.text('Ctrl+J'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('shortcuts:reset')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shortcuts:binding:search')),
          matching: find.text('Ctrl+K'),
        ),
        findsOneWidget,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(kShortcutBindingsPrefKey), isNull);
      expect(find.text('Shortcuts reset to defaults.'), findsOneWidget);
    });

    r9TestWidgets('phone layout hides the desktop-only entry', (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        desktop: false,
        initialQuery: const {'open': 'settings', 'section': 'general'},
      );
      expect(find.byKey(const ValueKey('settings:shortcuts')), findsNothing);
      expect(find.text('键盘快捷键'), findsNothing);
    });
  });
}
