import 'package:drift/drift.dart' show Value;
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/search_provider.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/pages/search_page.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// Search is one of the prototype's load-bearing surfaces: a debounced query,
/// relevance-ordered results, keyboard navigation over exactly the painted
/// rows, a no-results path that creates a same-named object, and a return
/// contract that puts the user back in the same query after a detail.
void main() {
  Future<void> openSearch(WidgetTester tester) async {
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField).first, text);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
  }

  r9TestWidgets('typing filters to matching to-dos and events', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    final calendar = (await db.select(db.calendars).get()).first;
    await seedTodo(db, summary: 'Buy milk');
    await seedTodo(db, summary: 'Write report');
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendar.id,
            summary: 'Milk delivery',
            startDt: DateTime(2026, 1, 5, 9),
            endDt: DateTime(2026, 1, 5, 10),
          ),
        );
    await tester.pumpAndSettle();

    await openSearch(tester);
    expect(find.byType(R9SearchPage), findsOneWidget);
    // The empty query owns an empty result set and offers both create paths.
    expect(find.text('New to-do'), findsWidgets);

    await type(tester, 'milk');
    expect(find.textContaining('Buy milk'), findsWidgets);
    expect(find.textContaining('Milk delivery'), findsWidgets);
    expect(find.text('To-dos · 1'.toUpperCase()), findsOneWidget);
    expect(find.text('Events · 1'.toUpperCase()), findsOneWidget);
    expect(find.textContaining('Write report'), findsNothing);
  });

  r9TestWidgets('arrow keys and Enter open the selected result', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Alpha task');
    await seedTodo(db, summary: 'Alpha second');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'alpha');
    expect(find.textContaining('Alpha task'), findsWidgets);

    // First ArrowDown selects the first painted row; Enter opens it.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(find.text('Alpha task'), findsWidgets);
  });

  r9TestWidgets('closing the detail returns to the same query', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Return here');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'return');
    await tester.tap(find.textContaining('Return here'));
    await tester.pumpAndSettle();

    expect(find.byType(R9DetailPane), findsOneWidget);

    // Esc closes the detail; the query and its rows come back (H01).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(R9SearchPage), findsOneWidget);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, 'return');
    expect(find.textContaining('Return here'), findsWidgets);
  });

  r9TestWidgets('no results offers creating a same-named object', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await openSearch(tester);
    await type(tester, 'nothing like this');

    expect(find.text('Nothing found for “nothing like this”'), findsOneWidget);
    await tester.tap(find.text('New to-do').last);
    await tester.pumpAndSettle();

    // The composer opens prefilled with the query and marked as search-created.
    final title = tester.widget<TextField>(find.byType(TextField).first);
    expect(title.controller?.text, 'nothing like this');
    expect(find.text('From search'), findsOneWidget);
  });

  r9TestWidgets('filter chip narrows results, resets selection and clears', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Plan open task');
    final doneId = await seedTodo(db, summary: 'Plan done task');
    await (db.update(db.todos)..where((t) => t.id.equals(doneId))).write(
      const TodosCompanion(status: Value('COMPLETED')),
    );
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'plan');
    expect(find.textContaining('Plan open task'), findsWidgets);
    expect(find.textContaining('Plan done task'), findsWidgets);

    // Open the filter sheet and choose Completed.
    await tester.tap(find.byKey(const ValueKey('search:filter-button')));
    await tester.pumpAndSettle();
    expect(find.text('Filter search'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('search-filter:status:completed')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-filter:apply')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Plan done task'), findsWidgets);
    expect(find.textContaining('Plan open task'), findsNothing);
    expect(find.text('1 filters active'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kSearchFilterPrefKey), contains('completed'));

    // Clear filters restores every result.
    await tester.tap(find.byKey(const ValueKey('search:clear-filters-chip')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Plan open task'), findsWidgets);
    expect(prefs.getString(kSearchFilterPrefKey), isNull);
  });

  r9TestWidgets('active filter with no matches explains and offers clear', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Plan open task');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'plan');
    await tester.tap(find.byKey(const ValueKey('search:filter-button')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('search-filter:status:completed')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-filter:apply')));
    await tester.pumpAndSettle();

    expect(find.text('No results match these filters'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search:clear-filters')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Plan open task'), findsWidgets);
  });

  r9TestWidgets('highlights matching substring case-insensitively in title', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: '周报Report季度Review');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'report');

    final richTexts = tester.widgetList<RichText>(
      find.descendant(
        of: find.byType(R9SearchPage),
        matching: find.byType(RichText),
      ),
    );
    var highlighted = false;
    for (final rt in richTexts) {
      rt.text.visitChildren((span) {
        if (span is TextSpan &&
            span.text == 'Report' &&
            span.style?.backgroundColor != null) {
          highlighted = true;
          return false;
        }
        return true;
      });
      if (highlighted) break;
    }
    expect(highlighted, isTrue);
  });

  r9TestWidgets('rapid query replacement ignores stale debounce result', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Alpha only item');
    await seedTodo(db, summary: 'Beta only item');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await tester.enterText(find.byType(TextField).first, 'alpha');
    await tester.pump(const Duration(milliseconds: 40));
    await tester.enterText(find.byType(TextField).first, 'beta');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();

    expect(find.textContaining('Beta only item'), findsWidgets);
    expect(find.textContaining('Alpha only item'), findsNothing);
  });

  r9TestWidgets('Enter during pending debounce opens new query row, not old', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'Alpha stale');
    await seedTodo(db, summary: 'Beta fresh');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'alpha');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();

    // Change query without waiting for debounce, then press Enter immediately.
    await tester.enterText(find.byType(TextField).first, 'beta');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.textContaining('Alpha stale'), findsNothing);
    expect(find.textContaining('Beta fresh'), findsWidgets);
  });

  r9TestWidgets('search input reserves vertical padding for descenders on mobile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'search'},
    );
    await tester.pumpAndSettle();

    final fieldFinder = find.byType(TextField).first;
    await tester.enterText(fieldFinder, 'abcdefghijklmnopqrstuvwxyz gjpqy');
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(fieldFinder);
    final decoration = field.decoration!;
    expect(decoration.isCollapsed, isNot(isTrue));
    final padding = decoration.contentPadding! as EdgeInsets;
    expect(padding.top, greaterThanOrEqualTo(4));
    expect(padding.bottom, greaterThanOrEqualTo(4));
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    'search keeps scroll offset and live-refreshes rows across detail return',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      var targetId = -1;
      for (var i = 0; i < 40; i++) {
        final id = await seedTodo(db, summary: 'ScrollItem $i');
        if (i == 25) targetId = id;
      }
      await tester.pumpAndSettle();

      await openSearch(tester);
      await type(tester, 'ScrollItem');

      final listViewFinder = find.descendant(
        of: find.byType(R9SearchPage),
        matching: find.byType(ListView),
      );
      final listFinder = find.descendant(
        of: listViewFinder,
        matching: find.byType(Scrollable),
      );
      await tester.drag(listViewFinder, const Offset(0, -400));
      await tester.pumpAndSettle();
      final scrollableState = tester.state<ScrollableState>(listFinder);
      final savedOffset = scrollableState.position.pixels;
      expect(savedOffset, greaterThan(0));

      final rowFinder = find.textContaining('ScrollItem 25');
      await tester.scrollUntilVisible(
        rowFinder,
        200,
        scrollable: listFinder,
      );
      await tester.pumpAndSettle();
      final offsetAtOpen =
          tester.state<ScrollableState>(listFinder).position.pixels;
      await tester.tap(rowFinder.first);
      await tester.pumpAndSettle();
      expect(find.byType(R9DetailPane), findsOneWidget);

      // Update the opened row while Detail is visible; live tableUpdates should
      // refresh the pinned search session.
      await (db.update(db.todos)..where((t) => t.id.equals(targetId))).write(
        const TodosCompanion(summary: Value('ScrollItem 25 updated')),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(R9SearchPage), findsOneWidget);
      final restoredList = find.descendant(
        of: find.descendant(
          of: find.byType(R9SearchPage),
          matching: find.byType(ListView),
        ),
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(restoredList).position.pixels,
        closeTo(offsetAtOpen, 2.0),
      );
      expect(
        ProviderScope.containerOf(
          tester.element(find.byType(R9SearchPage)),
        ).read(r9SearchProvider).pendingScroll,
        isNull,
      );
      expect(find.textContaining('ScrollItem 25 updated'), findsWidgets);
    },
  );

  r9TestWidgets('deep link search query overwrites previous query', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    await seedTodo(db, summary: 'OldQueryTask');
    await seedTodo(db, summary: 'NewLinkTask');
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'OldQueryTask');
    expect(find.textContaining('OldQueryTask'), findsWidgets);

    await updateR9Query(
      tester,
      db,
      const {'open': 'search', 'q': 'NewLinkTask'},
      locale: const Locale('en'),
    );

    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, 'NewLinkTask');
    expect(find.textContaining('NewLinkTask'), findsWidgets);
    expect(find.textContaining('OldQueryTask'), findsNothing);
  });

  r9TestWidgets('create button flushes pending debounce before seeding title', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    await openSearch(tester);
    await type(tester, 'alpha');

    // Type a new query and immediately tap New to-do before 120ms debounce.
    await tester.enterText(find.byType(TextField).first, 'fresh brand new');
    await tester.pump();
    // Only visible in empty/no-results states; use empty -> typed flow.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(
      find.text('Nothing found for “fresh brand new”'),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextField).first, 'flushed title');
    await tester.pump();
    await tester.tap(find.text('New to-do').last);
    await tester.pumpAndSettle();

    final title = tester.widget<TextField>(find.byType(TextField).first);
    expect(title.controller?.text, 'flushed title');
  });

  r9TestWidgets(
    'submitting search-created to-do clears returnPending so closing detail does not reopen search',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpR9App(tester, locale: const Locale('en'), desktop: true);
      await openSearch(tester);
      await type(tester, 'created from search');
      await tester.tap(find.text('New to-do').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Create to-do').last);
      await tester.pumpAndSettle();

      expect(find.text('Added: created from search'), findsOneWidget);
      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();
      expect(find.byType(R9DetailPane), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(R9DetailPane), findsNothing);
      expect(find.byType(R9SearchPage), findsNothing);
    },
  );
}
