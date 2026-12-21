import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';

import '../../support/r9_harness.dart';

/// Android system back and edge-to-edge insets: the shell must close its own
/// layers on back, and no page may draw its header underneath the status bar.
void main() {
  r9TestWidgets('system back closes the detail page before leaving the app', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final id = await seedTodo(db, summary: 'Back target');
    await updateR9Query(
      tester,
      db,
      {'tab': '2', 'open': 'todo', 'id': '$id'},
      locale: const Locale('en'),
    );
    expect(find.byType(R9DetailPane), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(R9DetailPane), findsNothing);
  });

  r9TestWidgets('system back closes an auxiliary overlay', (tester) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await updateR9Query(
      tester,
      db,
      {'open': 'settings'},
      locale: const Locale('en'),
    );
    expect(find.byType(R9SettingsPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(R9SettingsPage), findsNothing);
  });

  r9TestWidgets('system back minimizes the composer and keeps its draft', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));

    await tester.tap(find.text('Jot something down…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Draft kept');
    await tester.pump();
    expect(find.byType(R9ComposerSurface), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(R9ComposerSurface), findsNothing);
    // The draft survives the back gesture instead of being discarded.
    await tester.tap(find.text('Continue draft'));
    await tester.pumpAndSettle();
    expect(find.byType(R9ComposerSurface), findsOneWidget);
    expect(find.text('Draft kept'), findsOneWidget);
  });

  r9TestWidgets('mobile detail header clears the status bar inset', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(412, 800);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = await pumpR9App(tester, locale: const Locale('en'));
    final id = await seedTodo(db, summary: 'Inset target');
    await updateR9Query(
      tester,
      db,
      {'tab': '2', 'open': 'todo', 'id': '$id'},
      locale: const Locale('en'),
    );

    final back = find.byIcon(Icons.arrow_back);
    expect(back, findsOneWidget);
    expect(tester.getRect(back).top, greaterThanOrEqualTo(40));
    expect(find.byType(SafeArea), findsWidgets);
  });
}
