import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R9.1 §53: AI autonomy judgement on to-dos — row badge, detail badge and
/// reason, editor chips + reason, list filter chip/filtered marker/clear.
void main() {
  Future<Todo> readTodo(AppDatabase db, int id) =>
      (db.select(db.todos)..where((row) => row.id.equals(id))).getSingle();

  Future<void> setAutonomy(
    AppDatabase db,
    int id,
    String? autonomy,
    String? reason,
  ) async {
    await (db.update(db.todos)..where((row) => row.id.equals(id))).write(
      TodosCompanion(
        aiAutonomy: Value(autonomy),
        aiAutonomyReason: Value(reason),
      ),
    );
  }

  Future<void> openTodo(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
  }

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(R9TodoRow));

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit').last);
    await tester.pumpAndSettle();
  }

  Future<Finder> scrollDialogTo(WidgetTester tester, Finder target) async {
    final scrollable = find
        .descendant(of: find.byType(Dialog), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(target, 160, scrollable: scrollable);
    await tester.pumpAndSettle();
    return target;
  }

  // ── Rows ──────────────────────────────────────────────────────────────────

  r9TestWidgets('rows show the judgement badge only for judged to-dos', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final today = DateTime.now();
    final autoId = await seedTodo(db, summary: 'Auto task', dueDate: today);
    final humanId = await seedTodo(db, summary: 'Human task', dueDate: today);
    await seedTodo(db, summary: 'Unjudged task', dueDate: today);
    await setAutonomy(db, autoId, 'autonomous', 'No device needed');
    await setAutonomy(db, humanId, 'human_required', 'Needs a real phone');
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(
      find.descendant(of: rowOf('Auto task'), matching: find.text('AI can do it')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rowOf('Human task'), matching: find.text('Needs human')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rowOf('Unjudged task'), matching: find.text('AI can do it')),
      findsNothing,
    );
    expect(
      find.descendant(of: rowOf('Unjudged task'), matching: find.text('Needs human')),
      findsNothing,
    );
    expect(
      find.text('Not judged'),
      findsNothing,
      reason: 'unjudged rows hide the badge',
    );
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('a judged row fits a compact phone width at large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'text_scale': 'xlarge'},
    );
    final today = DateTime.now();
    final id = await seedTodo(
      db,
      summary: 'A long judged task title that wraps without overflowing',
      dueDate: today,
      priority: 3,
    );
    await setAutonomy(db, id, 'human_required', 'Requires signing on the device');
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(rowOf('A long judged task title that wraps without overflowing'), findsOneWidget);
    expect(find.text('Needs human'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // ── Detail ────────────────────────────────────────────────────────────────

  r9TestWidgets('detail shows the judgement badge and its reason', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final today = DateTime.now();
    final id = await seedTodo(db, summary: 'Detail task', dueDate: today);
    await setAutonomy(db, id, 'human_required', 'Needs a real account');
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(find.text('Detail task').first);
    await tester.pumpAndSettle();
    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(find.text('Needs human'), findsWidgets);
    expect(find.text('Reason: Needs a real account'), findsOneWidget);
  });

  // ── Editor ────────────────────────────────────────────────────────────────

  r9TestWidgets('editor sets the judgement and reason, then clears both', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final today = DateTime.now();
    final id = await seedTodo(db, summary: 'Editable task', dueDate: today);
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(find.text('Editable task').first);
    await tester.pumpAndSettle();
    await openEditor(tester);

    final humanChip = find.byKey(const ValueKey('autonomy:human_required'));
    await scrollDialogTo(tester, humanChip);
    await tester.tap(humanChip);
    await tester.pumpAndSettle();

    final reason = find.byKey(const ValueKey('autonomy:reason'));
    expect(reason, findsOneWidget);
    await tester.enterText(reason, '  Needs product sign-off  ');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    var saved = await readTodo(db, id);
    expect(saved.aiAutonomy, 'human_required');
    expect(saved.aiAutonomyReason, 'Needs product sign-off');

    // Re-open: the chip starts selected and the reason is prefilled. Tapping
    // the selected chip clears the judgement. Let the "Saved" snackbar clear
    // first so it no longer covers the detail footer.
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await openEditor(tester);
    final humanChipAgain = find.byKey(
      const ValueKey('autonomy:human_required'),
    );
    await scrollDialogTo(tester, humanChipAgain);
    expect(find.text('Needs product sign-off'), findsOneWidget);
    await tester.tap(humanChipAgain);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('autonomy:reason')), findsNothing);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    saved = await readTodo(db, id);
    expect(saved.aiAutonomy, isNull);
    expect(saved.aiAutonomyReason, isNull);
  });

  // ── Filter: desktop ───────────────────────────────────────────────────────

  r9TestWidgets('desktop filter panel keeps only the chosen judgement', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final today = DateTime.now();
    final autoId = await seedTodo(db, summary: 'Auto only', dueDate: today);
    final humanId = await seedTodo(db, summary: 'Human only', dueDate: today);
    await seedTodo(db, summary: 'Plain only', dueDate: today);
    await setAutonomy(db, autoId, 'autonomous', null);
    await setAutonomy(db, humanId, 'human_required', null);
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(find.widgetWithText(R9Button, 'Filter'));
    await tester.pumpAndSettle();
    expect(find.text('AI JUDGEMENT'), findsOneWidget);
    final autoChip = find.widgetWithText(R9Chip, 'AI can do it');
    await tester.ensureVisible(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(R9Button, 'Apply'));
    await tester.pumpAndSettle();

    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Human only'), findsNothing);
    expect(find.text('Plain only'), findsNothing);
    expect(find.text('Filtered'), findsOneWidget);
    // The active filter line offers a removable judgement chip and Clear.
    expect(
      find.descendant(
        of: find.widgetWithText(R9Chip, 'AI can do it'),
        matching: find.byIcon(Icons.close),
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(R9Button, 'Clear'), findsOneWidget);

    // Opening the filter sheet again keeps the chosen chip selected.
    await tester.tap(find.widgetWithText(R9Button, 'Filtered'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<R9Chip>(
            find.descendant(of: find.byType(Dialog), matching: autoChip),
          )
          .selected,
      isTrue,
    );
    await tester.tap(find.widgetWithText(R9Button, 'Clear filters'));
    await tester.pumpAndSettle();

    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Human only'), findsOneWidget);
    expect(find.text('Plain only'), findsOneWidget);
    expect(find.text('Filtered'), findsNothing);
    expect(find.widgetWithText(R9Button, 'Filter'), findsOneWidget);
  });

  r9TestWidgets('removing the judgement chip keeps the calendar filter', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Work',
            color: const Value('#5F7183'),
          ),
        );
    final work = (await db.select(db.calendars).get())
        .firstWhere((calendar) => calendar.name == 'Work')
        .id;
    final today = DateTime.now();
    final personalAuto = await seedTodo(db, summary: 'Personal auto', dueDate: today);
    final workAuto = await seedTodo(
      db,
      summary: 'Work auto',
      dueDate: today,
      calendarId: work,
    );
    await seedTodo(db, summary: 'Work plain', dueDate: today, calendarId: work);
    await setAutonomy(db, personalAuto, 'autonomous', null);
    await setAutonomy(db, workAuto, 'autonomous', null);
    await tester.pumpAndSettle();
    await openTodo(tester);

    await tester.tap(find.widgetWithText(R9Button, 'Filter'));
    await tester.pumpAndSettle();
    final workChip = find.widgetWithText(R9Chip, 'Work');
    await tester.ensureVisible(workChip);
    await tester.pumpAndSettle();
    await tester.tap(workChip);
    await tester.pumpAndSettle();
    final autoChip = find.widgetWithText(R9Chip, 'AI can do it');
    await tester.ensureVisible(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(R9Button, 'Apply'));
    await tester.pumpAndSettle();

    expect(find.text('Work auto'), findsOneWidget);
    expect(find.text('Work plain'), findsNothing);
    expect(find.text('Personal auto'), findsNothing);

    // Remove only the judgement chip: the Work calendar filter stays.
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(R9Chip, 'AI can do it'),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Work auto'), findsOneWidget);
    expect(find.text('Work plain'), findsOneWidget);
    expect(find.text('Personal auto'), findsNothing);
    expect(find.text('Filtered'), findsOneWidget);
  });

  // ── Filter: phone ─────────────────────────────────────────────────────────

  r9TestWidgets('phone filter panel marks the view filtered and clears', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final today = DateTime.now();
    final autoId = await seedTodo(db, summary: 'Auto only', dueDate: today);
    await seedTodo(db, summary: 'Plain only', dueDate: today);
    await setAutonomy(db, autoId, 'autonomous', null);
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.byTooltip('Filter'), findsOneWidget);
    await tester.tap(find.byTooltip('Filter'));
    await tester.pumpAndSettle();
    final autoChip = find.widgetWithText(R9Chip, 'AI can do it');
    await tester.ensureVisible(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(autoChip);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(R9Button, 'Apply'));
    await tester.pumpAndSettle();

    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Plain only'), findsNothing);
    // The phone filter button carries the filtered-marker tooltip.
    expect(find.byTooltip('Filtered'), findsOneWidget);

    await tester.tap(find.byTooltip('Filtered'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(R9Button, 'Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Plain only'), findsOneWidget);
    expect(find.byTooltip('Filter'), findsOneWidget);
  });

  // ── Persistence / restore ─────────────────────────────────────────────────

  r9TestWidgets('stored autonomy filter restores on a cold start', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'r9_workspace_autonomy_filter': 'autonomous'},
    );
    final today = DateTime.now();
    final autoId = await seedTodo(db, summary: 'Auto only', dueDate: today);
    await seedTodo(db, summary: 'Plain only', dueDate: today);
    await setAutonomy(db, autoId, 'autonomous', null);
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Plain only'), findsNothing);
    expect(find.text('Filtered'), findsOneWidget);
  });

  r9TestWidgets('an unknown stored judgement token is ignored', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'r9_workspace_autonomy_filter': 'bogus'},
    );
    final today = DateTime.now();
    await seedTodo(db, summary: 'Auto only', dueDate: today);
    await seedTodo(db, summary: 'Plain only', dueDate: today);
    await tester.pumpAndSettle();
    await openTodo(tester);

    expect(find.text('Auto only'), findsOneWidget);
    expect(find.text('Plain only'), findsOneWidget);
    expect(find.text('Filtered'), findsNothing);
  });
}
