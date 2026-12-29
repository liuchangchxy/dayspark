import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// Task 01a2bf9a-fe07: the desktop master-detail right pane (>=1180px) is
/// resizable from its left edge, clamped to the window and persisted.
void main() {
  const handleKey = ValueKey('r9-detail-pane-resize-handle');

  Future<void> openFirstTodoDetail(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Resizable task').first);
    await tester.pumpAndSettle();
  }

  Future<void> pumpDesktopWithTodo(
    WidgetTester tester, {
    Map<String, Object> preferences = const {},
  }) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: preferences,
    );
    await seedTodo(db, summary: 'Resizable task');
    await tester.pumpAndSettle();
    await openFirstTodoDetail(tester);
    expect(find.byType(R9DetailPane), findsOneWidget);
  }

  double paneWidth(WidgetTester tester) =>
      tester.getSize(find.byType(R9DetailPane)).width;

  test(
    'clamp keeps the pane within 320..720, half the window and the master minimum',
    () {
      // 1440 wide: the master keeps 840px, so max is 1440 - 840 = 600.
      expect(R9Size.clampDetailPaneWidth(400, 1440), 400);
      expect(R9Size.clampDetailPaneWidth(100, 1440), 320);
      expect(R9Size.clampDetailPaneWidth(2000, 1440), 600);
      // 1600 wide: min(720, 800, 1600 - 840) = 720, the absolute cap.
      expect(R9Size.clampDetailPaneWidth(2000, 1600), 720);
      // 1180 wide: min(720, 590, 340) = 340.
      expect(R9Size.clampDetailPaneWidth(900, 1180), 340);
      expect(R9Size.clampDetailPaneWidth(400, 1180), 340);
      expect(R9Size.clampDetailPaneWidth(200, 1180), 320);
      // Degenerate window narrower than the master min keeps a valid range.
      expect(R9Size.clampDetailPaneWidth(400, 400), 0);
    },
  );

  r9TestWidgets('desktop detail pane opens at 400 with a resize handle', (
    tester,
  ) async {
    await pumpDesktopWithTodo(tester);
    expect(paneWidth(tester), R9Size.detailPaneWidth);
    expect(find.byKey(handleKey), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is MouseRegion &&
            widget.cursor == SystemMouseCursors.resizeLeftRight,
      ),
      findsOneWidget,
    );
  });

  r9TestWidgets(
    'dragging the left edge widens and narrows the pane, then persists',
    (tester) async {
      await pumpDesktopWithTodo(tester);

      // Drag left 100px: the pane widens to 500.
      await tester.drag(find.byKey(handleKey), const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(paneWidth(tester), closeTo(500, 0.01));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('r9_detail_pane_width'), closeTo(500, 0.01));

      // Drag right 260px: 500 - 260 = 240, clamped up to the 320 minimum.
      await tester.drag(find.byKey(handleKey), const Offset(260, 0));
      await tester.pumpAndSettle();
      expect(paneWidth(tester), closeTo(R9Size.detailPaneMinWidth, 0.01));
      expect(
        prefs.getDouble('r9_detail_pane_width'),
        closeTo(R9Size.detailPaneMinWidth, 0.01),
      );
    },
  );

  r9TestWidgets('dragging past the cap clamps to the window-derived maximum', (
    tester,
  ) async {
    await pumpDesktopWithTodo(tester);

    // 1440 wide: the master minimum caps the pane at 1440 - 840 = 600.
    await tester.drag(find.byKey(handleKey), const Offset(-1200, 0));
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(600, 0.01));

    // 1600 wide: min(720, 800, 760) = 720, the absolute cap.
    tester.view.physicalSize = const Size(1600, 960);
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(600, 0.01));
    await tester.drag(find.byKey(handleKey), const Offset(-400, 0));
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(R9Size.detailPaneMaxWidth, 0.01));

    // 1180 wide: min(720, 590, 340) = 340.
    tester.view.physicalSize = const Size(1180, 960);
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(340, 0.01));
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    'narrowing the window re-clamps without overwriting the saved width',
    (tester) async {
      await pumpDesktopWithTodo(tester);
      await tester.drag(find.byKey(handleKey), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(paneWidth(tester), closeTo(600, 0.01));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble('r9_detail_pane_width'), closeTo(600, 0.01));

      // 1180 wide: the pane shrinks to 340 on screen, the stored 600 stays.
      tester.view.physicalSize = const Size(1180, 960);
      await tester.pumpAndSettle();
      expect(paneWidth(tester), closeTo(340, 0.01));
      expect(prefs.getDouble('r9_detail_pane_width'), closeTo(600, 0.01));

      // Back to 1600: the saved width returns.
      tester.view.physicalSize = const Size(1600, 960);
      await tester.pumpAndSettle();
      expect(paneWidth(tester), closeTo(600, 0.01));
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets('double-tapping the handle restores the 400 default', (
    tester,
  ) async {
    await pumpDesktopWithTodo(tester);
    await tester.drag(find.byKey(handleKey), const Offset(-120, 0));
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(520, 0.01));

    await tester.tap(find.byKey(handleKey));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(handleKey));
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(R9Size.detailPaneWidth, 0.01));

    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getDouble('r9_detail_pane_width'),
      closeTo(R9Size.detailPaneWidth, 0.01),
    );
  });

  r9TestWidgets('saved width survives a cold restart', (tester) async {
    await pumpDesktopWithTodo(tester);
    await tester.drag(find.byKey(handleKey), const Offset(-150, 0));
    await tester.pumpAndSettle();
    expect(paneWidth(tester), closeTo(550, 0.01));
    final saved = (await SharedPreferences.getInstance()).getDouble(
      'r9_detail_pane_width',
    )!;
    expect(saved, closeTo(550, 0.01));

    // Cold start: a fresh shell reading the persisted preference.
    await pumpDesktopWithTodo(
      tester,
      preferences: {'r9_detail_pane_width': saved},
    );
    expect(paneWidth(tester), closeTo(550, 0.01));
  });

  r9TestWidgets(
    'legacy int, string, or invalid width prefs restore safely without aborting',
    (tester) async {
      // Legacy int value restores cleanly (and other prefs still restore).
      await pumpDesktopWithTodo(
        tester,
        preferences: {'r9_detail_pane_width': 520, 'r9_plan_open': false},
      );
      expect(paneWidth(tester), closeTo(520, 0.01));

      // Legacy string numeric value restores cleanly.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await pumpDesktopWithTodo(
        tester,
        preferences: {'r9_detail_pane_width': '540.5'},
      );
      expect(paneWidth(tester), closeTo(540.5, 0.01));

      // Unparseable string and wrong type fall back safely to default 400.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await pumpDesktopWithTodo(
        tester,
        preferences: {'r9_detail_pane_width': 'not-a-number'},
      );
      expect(paneWidth(tester), R9Size.detailPaneWidth);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await pumpDesktopWithTodo(
        tester,
        preferences: {'r9_detail_pane_width': true},
      );
      expect(paneWidth(tester), R9Size.detailPaneWidth);
    },
  );

  r9TestWidgets(
    'narrow desktop detail still replaces the page, without a handle',
    (tester) async {
      await pumpDesktopWithTodo(tester);
      tester.view.physicalSize = const Size(1100, 960);
      await tester.pumpAndSettle();
      expect(find.byType(R9DetailPane), findsOneWidget);
      expect(find.byKey(handleKey), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'minimum and maximum widths render every page without overflow',
    (tester) async {
      for (final width in const [Size(1180, 960), Size(1440, 960)]) {
        for (final pane in [
          R9Size.detailPaneMinWidth,
          R9Size.detailPaneMaxWidth,
        ]) {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          tester.view.physicalSize = width;
          await pumpDesktopWithTodo(
            tester,
            preferences: {'r9_detail_pane_width': pane},
          );
          expect(tester.takeException(), isNull, reason: '$width pane $pane');
          // Calendar toolbar and the To-dos list head also share the row.
          for (final tab in ['Calendar', 'To-dos', 'Today']) {
            await tester.tap(find.text(tab).last, warnIfMissed: false);
            await tester.pumpAndSettle();
            expect(
              tester.takeException(),
              isNull,
              reason: '$width pane $pane $tab',
            );
          }
        }
      }
    },
  );
}
