import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/me_page.dart';
import 'package:dayspark/ui/r9/pages/recurring_page.dart';
import 'package:dayspark/ui/r9/pages/settings/account_settings.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:dayspark/ui/r9/pages/system_calendar_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R9.1 §54: desktop/phone entry parity.
/// A. Desktop Settings column embeds Review & stats, System calendars,
///    Account & sync and Repeating items in its right pane.
/// B. Phone Me hub hosts 空间.
/// C. Desktop top bar consolidates Account/sync & Settings into the sync pill
///    and settings gear (no redundant avatar menu).
/// D. Phone Todo page hosts 待安排 N 项; row right-click opens the row menu.
void main() {
  Future<void> openTodo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(R9TodoRow));

  // ── A. Desktop Settings column ────────────────────────────────────────────

  r9TestWidgets('desktop Settings column embeds Review & stats', (tester) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings'},
    );
    expect(find.byType(R9SettingsPage), findsOneWidget);
    final statsNav = find.text('Review & stats');
    await tester.ensureVisible(statsNav);
    await tester.pumpAndSettle();
    expect(statsNav, findsOneWidget);
    expect(find.text('System calendars'), findsOneWidget);

    await tester.tap(statsNav);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.byType(R9StatsPage), findsOneWidget);
  });

  r9TestWidgets('desktop Settings column embeds System calendars', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings'},
    );
    final sysCalNav = find.text('System calendars');
    await tester.ensureVisible(sysCalNav);
    await tester.pumpAndSettle();
    await tester.tap(sysCalNav);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.byType(R9SystemCalendarPage), findsOneWidget);
  });

  r9TestWidgets(
    'desktop Settings column embeds Account & sync and Repeating items',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        initialQuery: const {'open': 'settings'},
      );
      final accountNav = find.text('Account & sync');
      await tester.ensureVisible(accountNav);
      await tester.pumpAndSettle();
      await tester.tap(accountNav);
      await tester.pumpAndSettle();
      expect(find.byType(R9SettingsPage), findsOneWidget);
      expect(find.byType(R9AccountSettings), findsOneWidget);

      final recurringNav = find.text('Repeating items');
      await tester.ensureVisible(recurringNav);
      await tester.pumpAndSettle();
      await tester.tap(recurringNav);
      await tester.pumpAndSettle();
      expect(find.byType(R9SettingsPage), findsOneWidget);
      expect(find.byType(R9RecurringPage), findsOneWidget);
    },
  );

  // ── B. Phone Me hub Spaces entry ──────────────────────────────────────────

  r9TestWidgets('phone Me opens Spaces settings section', (tester) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await tester.tap(find.text('Me').last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Spaces'),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    // Built-in personal + shared spaces, each carrying a live count.
    expect(find.text('Spaces'), findsOneWidget);
    expect(find.text('2'), findsWidgets);

    await tester.tap(find.text('Spaces').first);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.text('MY SPACES'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.byType(R9MePage), findsOneWidget);
  });

  // ── C. Desktop sync pill & settings button ────────────────────────────────

  r9TestWidgets('desktop top bar replaces avatar menu with sync pill and settings gear', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    expect(find.byKey(const ValueKey('r9-avatar-menu')), findsNothing);
    final syncPill = find.byKey(const ValueKey('r9-sync-pill'));
    final settingsBtn = find.byKey(const ValueKey('r9-settings-button'));
    expect(syncPill, findsOneWidget);
    expect(settingsBtn, findsOneWidget);
    expect(find.text('On this device'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(syncPill),
    );

    // Tapping the sync pill opens Settings directly on the Account & sync rail item.
    await tester.tap(syncPill);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.byType(R9AccountSettings), findsOneWidget);
    expect(container.read(r9WorkspaceProvider).settingsSection, 'account');

    // Close Settings, then tap the gear button to open Settings.
    await tester.tap(find.text('Back to workspace'));
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsNothing);

    await tester.tap(settingsBtn);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
  });

  r9TestWidgets('sync pill and settings gear reflect their active states', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    Color pillBorder() {
      final container = tester.widget<Container>(
        find.descendant(
          of: find.byKey(const ValueKey('r9-sync-pill')),
          matching: find.byType(Container),
        ).first,
      );
      final decoration = container.decoration! as BoxDecoration;
      return (decoration.border! as Border).top.color;
    }

    final idleBorder = pillBorder();
    final settingsBtn = find.byKey(const ValueKey('r9-settings-button'));
    expect(tester.widget<R9IconButton>(settingsBtn).active, isFalse);

    await tester.tap(settingsBtn);
    await tester.pumpAndSettle();
    expect(tester.widget<R9IconButton>(settingsBtn).active, isTrue);
    expect(pillBorder(), idleBorder);

    await tester.tap(find.byKey(const ValueKey('r9-sync-pill')));
    await tester.pumpAndSettle();
    expect(pillBorder(), isNot(idleBorder));
    expect(tester.widget<R9IconButton>(settingsBtn).active, isFalse);
  });

  // ── D1. Phone Todo 待安排 entry ───────────────────────────────────────────

  r9TestWidgets('phone Todo opens the planning sheet with its count', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('zh'));
    await seedTodo(db, summary: '写季度复盘');
    await tester.pumpAndSettle();
    await openTodo(tester, '待办');

    final entry = find.byKey(const ValueKey('todo:planning-entry'));
    expect(entry, findsOneWidget);
    expect(find.text('待安排 1 项'), findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.text('待安排'), findsWidgets);
    expect(find.text('写季度复盘'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);
  });

  // ── D2. Row right-click menu ──────────────────────────────────────────────

  Future<void> rightClick(WidgetTester tester, Finder target) async {
    await tester.tapAt(
      tester.getCenter(target),
      buttons: kSecondaryMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
  }

  r9TestWidgets('desktop row right-click opens the same row menu', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await seedTodo(db, summary: 'Right click task');
    await tester.pumpAndSettle();
    await openTodo(tester, 'To-dos');

    await rightClick(tester, find.text('Right click task'));
    expect(find.text('Open details'), findsOneWidget);
    expect(find.text('Schedule a time'), findsOneWidget);
    expect(find.text('Delete whole series'), findsOneWidget);

    await tester.tap(find.text('Open details').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(find.text('Right click task'), findsWidgets);
  });

  r9TestWidgets('phone compact row right-click opens the row menu', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await seedTodo(db, summary: 'Compact right click');
    await tester.pumpAndSettle();
    await openTodo(tester, 'To-dos');

    // Compact phone rows have no trailing more button; the context menu is
    // the only way to reach details/trash from the row menu there.
    expect(
      find.descendant(
        of: rowOf('Compact right click'),
        matching: find.byIcon(Icons.more_horiz),
      ),
      findsNothing,
    );
    await rightClick(tester, find.text('Compact right click'));
    expect(find.text('Open details'), findsOneWidget);
    expect(find.text('Schedule a time'), findsOneWidget);
    expect(find.text('Delete whole series'), findsOneWidget);

    await tester.tap(find.text('Open details').last);
    await tester.pumpAndSettle();
    expect(find.text('Compact right click'), findsWidgets);
  });
}
