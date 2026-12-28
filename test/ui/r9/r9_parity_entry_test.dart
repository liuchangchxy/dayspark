import 'package:dayspark/ui/r9/pages/account_page.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/me_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:dayspark/ui/r9/pages/system_calendar_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R9.1 §54: desktop/phone entry parity.
/// A. Desktop Settings column hosts 统计与复盘 / 系统日历.
/// B. Phone Me hub hosts 空间.
/// C. Desktop top-bar avatar menu hosts 账号与同步 / 我的 / 设置.
/// D. Phone Todo page hosts 待安排 N 项; row right-click opens the row menu.
void main() {
  Future<void> openTodo(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(R9TodoRow));

  // ── A. Desktop Settings column ────────────────────────────────────────────

  r9TestWidgets('desktop Settings column opens Review & stats', (tester) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings'},
    );
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.text('Review & stats'), findsOneWidget);
    expect(find.text('System calendars'), findsOneWidget);

    await tester.tap(find.text('Review & stats'));
    await tester.pumpAndSettle();
    expect(find.byType(R9StatsPage), findsOneWidget);
    expect(find.byType(R9SettingsPage), findsNothing);
  });

  r9TestWidgets('desktop Settings column opens System calendars', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      initialQuery: const {'open': 'settings'},
    );
    await tester.tap(find.text('System calendars'));
    await tester.pumpAndSettle();
    expect(find.byType(R9SystemCalendarPage), findsOneWidget);
    expect(find.byType(R9SettingsPage), findsNothing);
  });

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

  // ── C. Desktop avatar menu ────────────────────────────────────────────────

  r9TestWidgets('desktop avatar menu reaches account, Me and settings', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    // Sync dot and settings gear stay in the top bar.
    expect(find.text('On this device'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);

    final avatar = find.byKey(const ValueKey('r9-avatar-menu'));
    expect(avatar, findsOneWidget);

    await tester.tap(avatar);
    await tester.pumpAndSettle();
    expect(find.text('Account & sync'), findsOneWidget);
    expect(find.text('Me'), findsOneWidget);
    expect(find.text('Settings'), findsWidgets);
    await tester.tap(find.text('Me').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9MePage), findsOneWidget);

    await tester.tap(avatar);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);

    await tester.tap(avatar);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account & sync').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9AccountPage), findsOneWidget);
  });

  r9TestWidgets('avatar reflects the active Me view', (tester) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    Color borderOf(Finder avatar) {
      final container = tester.widget<Container>(
        find.descendant(of: avatar, matching: find.byType(Container)).first,
      );
      final decoration = container.decoration! as BoxDecoration;
      return (decoration.border! as Border).top.color;
    }

    final avatar = find.byKey(const ValueKey('r9-avatar-menu'));
    final idleBorder = borderOf(avatar);
    await tester.tap(avatar);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Me').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9MePage), findsOneWidget);
    expect(borderOf(avatar), isNot(idleBorder));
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
