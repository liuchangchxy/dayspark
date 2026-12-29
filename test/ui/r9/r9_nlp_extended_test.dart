import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/ai_proposal.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// P2-5: the extended parser reaches the composer chips and the AI review, and
/// nothing is written until the user applies or confirms.
void main() {
  ProviderContainer containerOf(WidgetTester tester, Finder finder) =>
      ProviderScope.containerOf(tester.element(finder));

  r9TestWidgets('a repeat word becomes a repeat chip and applies without writing', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo'},
    );
    await tester.enterText(find.byType(TextField).first, '每周一上午十点例会');
    await tester.pump();

    expect(find.textContaining('设为重复'), findsOneWidget);
    expect(find.textContaining('设为截止'), findsOneWidget);
    // Typing alone never writes.
    expect(await db.select(db.todos).get(), isEmpty);

    await tester.tap(find.textContaining('设为重复'));
    await tester.pump();
    final draft = containerOf(
      tester,
      find.byType(R9ComposerSurface),
    ).read(r9ComposerProvider)!;
    expect(draft.repeatRule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(draft.due, isNull);
    // The date/plan chips stay available after the repeat chip is applied.
    expect(find.textContaining('设为截止'), findsOneWidget);
    expect(await db.select(db.todos).get(), isEmpty);

    await tester.tap(find.textContaining('设为截止'));
    await tester.pump();
    final applied = containerOf(
      tester,
      find.byType(R9ComposerSurface),
    ).read(r9ComposerProvider)!;
    expect(applied.repeatRule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(applied.due, isNotNull);
    expect(applied.due!.hour, 10);
    expect(applied.due!.weekday, DateTime.monday);
    expect(await db.select(db.todos).get(), isEmpty);
  });

  r9TestWidgets('an ambiguous date offers both readings as separate chips', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo'},
    );
    await tester.enterText(find.byType(TextField).first, '3/4交稿');
    await tester.pump();

    final dueChips = find.textContaining('设为截止');
    expect(dueChips, findsNWidgets(2));
    expect(find.text('设为截止 3 月 4 日'), findsOneWidget);
    expect(find.text('设为截止 4 月 3 日'), findsOneWidget);
  });

  r9TestWidgets('an impossible repeat reports an error instead of a chip', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo'},
    );
    await tester.enterText(find.byType(TextField).first, '每月32号交租');
    await tester.pump();

    expect(find.textContaining('重复规则无效'), findsOneWidget);
    expect(find.textContaining('设为重复'), findsNothing);
    expect(find.textContaining('设为截止'), findsNothing);
    expect(await db.select(db.todos).get(), isEmpty);
  });

  r9TestWidgets('capture L0 hints the primary date and the repeat word only', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo', 'quickAdd': '1'},
    );
    await tester.enterText(find.byType(TextField).first, '每天喝水');
    await tester.pump();

    // A cadence alone is not a deadline: only the repeat chip is offered.
    expect(find.textContaining('识别到'), findsOneWidget);
    expect(find.text('设为重复'), findsOneWidget);
    expect(find.text('设为截止'), findsNothing);
    expect(await db.select(db.todos).get(), isEmpty);

    await tester.enterText(find.byType(TextField).first, '每天8点喝水');
    await tester.pump();
    expect(find.text('设为重复'), findsOneWidget);
    expect(find.text('设为截止'), findsOneWidget);
    expect(await db.select(db.todos).get(), isEmpty);
  });

  r9TestWidgets('AI proposal turns a repeat sentence into a real recurring to-do', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'feature_aiAssistant': true},
    );
    await tester.tap(find.text('AI'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'every Monday standup notes');
    await tester.pump();
    await tester.tap(find.text('Generate proposal'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm proposal'), findsOneWidget);
    // Generating only proposes; nothing is written before Apply.
    expect(await db.select(db.todos).get(), isEmpty);
    expect(
      find.widgetWithText(TextField, 'standup notes'),
      findsOneWidget,
    );

    await tester.tap(find.text('Apply all'));
    await tester.pumpAndSettle();

    final todos = await db.select(db.todos).get();
    expect(todos, hasLength(1));
    expect(todos.single.summary, 'standup notes');
    expect(todos.single.rrule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(todos.single.recurrenceLegacyState, 'knownZoned');
    expect(todos.single.dueHasTime, isFalse);
  });

  r9TestWidgets('composer save writes the suggested repeat rule', (tester) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      initialQuery: const {'composer': 'todo'},
    );
    await tester.enterText(find.byType(TextField).first, '每周一例会');
    await tester.pump();
    await tester.tap(find.textContaining('设为重复'));
    await tester.pump();
    await tester.tap(find.text('创建待办'));
    await tester.pumpAndSettle();

    final row = (await db.select(db.todos).get()).single;
    expect(row.summary, '每周一例会');
    expect(row.rrule, 'FREQ=WEEKLY;BYDAY=MO');
    expect(row.recurrenceLegacyState, 'knownZoned');
    expect(row.dueDate, isNull);
  });

  test('a repeat word applies as a suggestion on the draft only', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, title: '每天喝水'),
      now: DateTime(2026, 12, 16, 9),
    );
    notifier.setTitle('每天喝水');
    final draft = container.read(r9ComposerProvider)!;
    expect(draft.repeatRule, isNull);
    expect(draft.due, isNull);
    final repeat = draft.suggestions.singleWhere(
      (s) => s.action == R9SuggestionAction.repeat,
    );
    notifier.applySuggestion(repeat);
    final applied = container.read(r9ComposerProvider)!;
    expect(applied.repeatRule, 'FREQ=DAILY');
    expect(applied.due, isNull);
    expect(applied.suggestions, isEmpty);
  });

  test('applying one alternative does not apply the other reading', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, title: '3/4交稿'),
      now: DateTime(2026, 12, 16, 9),
    );
    notifier.setTitle('3/4交稿');
    final draft = container.read(r9ComposerProvider)!;
    final alternatives = draft.suggestions
        .where((s) => s.action == R9SuggestionAction.due)
        .toList();
    expect(alternatives, hasLength(2));
    // Apply the second reading; its source is still the current title.
    notifier.applySuggestion(alternatives[1]);
    final applied = container.read(r9ComposerProvider)!;
    expect(applied.due!.month, 4);
    expect(applied.due!.day, 3);
    expect(applied.dueHasTime, isFalse);
    // The other reading is gone with the chips, and nothing else was set.
    expect(applied.suggestions, isEmpty);
    expect(applied.planStart, isNull);
  });

  test('suggestions are recomputed against the edited title', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(r9ComposerProvider.notifier);
    notifier.open(
      const R9ComposerSeed(kind: R9ComposerKind.todo, title: '每周一例会'),
      now: DateTime(2026, 12, 16, 9),
    );
    notifier.setTitle('每周一例会');
    final before = container.read(r9ComposerProvider)!;
    final stale = before.suggestions.firstWhere(
      (s) => s.action == R9SuggestionAction.repeat,
    );
    notifier.setTitle('每周五例会');
    // The stale chip was parsed from older text; it is replaced by the fresh
    // reading instead of applying the old cadence to the new title.
    notifier.applySuggestion(stale);
    final after = container.read(r9ComposerProvider)!;
    expect(after.repeatRule, isNull);
    expect(
      after.suggestions.any(
        (s) =>
            s.action == R9SuggestionAction.repeat &&
            s.result.repeatRule == 'FREQ=WEEKLY;BYDAY=FR',
      ),
      isTrue,
    );
  });

  test('a stored proposal record keeps its repeat rule', () {
    final item = R9ProposalItem(
      kind: R9ProposalKind.todo,
      kindLabel: 'To-do',
      calendarId: 1,
      title: '喝水',
      due: DateTime(2026, 12, 16),
      repeatRule: 'FREQ=DAILY',
    );
    final restored = R9ProposalItem.fromJson(item.toJson());
    expect(restored.repeatRule, 'FREQ=DAILY');
  });
}
