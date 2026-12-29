import 'dart:async';

import 'package:dayspark/domain/providers/calendar_view_provider.dart';
import 'package:dayspark/domain/providers/events_provider.dart';
import 'package:dayspark/domain/providers/spaces_provider.dart';
import 'package:dayspark/domain/providers/tags_provider.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/planning_panel.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  Future<void> openSection(WidgetTester tester, String label) async {
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    final entry = find.descendant(
      of: find.byType(ListView),
      matching: find.text(label),
    );
    await tester.scrollUntilVisible(
      entry,
      140,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(entry.first);
    await tester.pumpAndSettle();
  }

  r9TestWidgets(
    'deleting the selected space clears r9WorkspaceProvider.spaceFilter',
    (tester) async {
      final db = await pumpR9App(tester, locale: const Locale('en'));
      final element = tester.element(find.byType(MaterialApp).first);
      final container = ProviderScope.containerOf(element, listen: false);
      await container.read(createSpaceProvider)((
        name: 'Studio',
        slug: 'studio',
        description: null,
      ));
      container.read(r9WorkspaceProvider.notifier).setSpaceFilter('studio');
      expect(container.read(r9WorkspaceProvider).spaceFilter, 'studio');

      await openSection(tester, 'Spaces');
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(container.read(r9WorkspaceProvider).spaceFilter, isNull);
      final remaining = await db.select(db.spaces).get();
      expect(remaining.any((s) => s.slug == 'studio'), isFalse);
    },
  );

  r9TestWidgets(
    'deleting the selected calendar clears calendarFilterId and hiddenCalendarIds',
    (tester) async {
      await pumpR9App(tester, locale: const Locale('en'));
      final element = tester.element(find.byType(MaterialApp).first);
      final container = ProviderScope.containerOf(element, listen: false);
      final calId = await container.read(createCalendarProvider)(
        name: 'TempCal',
        color: '#2563EB',
      );
      container.read(r9WorkspaceProvider.notifier).setFilter(
            calendarId: calId,
            tagId: 42,
          );
      container.read(hiddenCalendarIdsProvider.notifier).replace({calId});

      await openSection(tester, 'Calendars');
      await tester.tap(find.text('TempCal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete this calendar').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      final workspace = container.read(r9WorkspaceProvider);
      expect(workspace.calendarFilterId, isNull);
      expect(workspace.tagFilterId, 42);
      expect(container.read(hiddenCalendarIdsProvider), isNot(contains(calId)));
    },
  );

  r9TestWidgets(
    'setDefault calendar ignores rapid double taps while busy',
    (tester) async {
      var calls = 0;
      final gate = Completer<void>();
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        overrides: [
          setDefaultCalendarProvider.overrideWithValue((_) async {
            calls++;
            await gate.future;
          }),
        ],
      );
      final element = tester.element(find.byType(MaterialApp).first);
      final container = ProviderScope.containerOf(element, listen: false);
      await container.read(createCalendarProvider)(
        name: 'Secondary',
        color: '#2563EB',
      );

      await openSection(tester, 'Calendars');
      await tester.tap(find.text('Secondary'));
      await tester.pumpAndSettle();

      final button = find.text('Set as default').last;
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();

      expect(calls, 1);
      gate.complete();
      await tester.pumpAndSettle();
    },
  );

  r9TestWidgets(
    'deleting the selected tag clears tagFilterId from row delete and editor delete',
    (tester) async {
      await pumpR9App(tester, locale: const Locale('en'));
      final element = tester.element(find.byType(MaterialApp).first);
      final container = ProviderScope.containerOf(element, listen: false);
      final tagId1 = await container.read(createTagProvider)(name: 'Alpha');
      final tagId2 = await container.read(createTagProvider)(name: 'Beta');

      await openSection(tester, 'Tags');

      // 1. Row delete
      container.read(r9WorkspaceProvider.notifier).setFilter(
            calendarId: 7,
            tagId: tagId1,
          );
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).tagFilterId, isNull);
      expect(container.read(r9WorkspaceProvider).calendarFilterId, 7);

      // 2. Editor delete
      container.read(r9WorkspaceProvider.notifier).setFilter(
            calendarId: 7,
            tagId: tagId2,
          );
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete tag').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).tagFilterId, isNull);
      expect(container.read(r9WorkspaceProvider).calendarFilterId, 7);
    },
  );

  r9TestWidgets(
    'planning rail and mobile month/week use stable PageStorageKeys',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: false,
        initialQuery: const {'tab': '1', 'calview': 'month'},
        preferences: const {'calendar_view_mode': 'month'},
      );
      await tester.pumpAndSettle();

      final element = tester.element(find.byType(CalendarPage));
      final container = ProviderScope.containerOf(element, listen: false);
      final browse = container.read(r9WorkspaceProvider).browseDate;

      final monthList = find.byKey(
        PageStorageKey('calendar-month-${browse.year}-${browse.month}'),
      );
      expect(monthList, findsOneWidget);

      // Selecting another day in the same month keeps the same PageStorageKey.
      final otherDay = browse.day == 15 ? 10 : 15;
      container
          .read(r9WorkspaceProvider.notifier)
          .setBrowseDate(DateTime(browse.year, browse.month, otherDay));
      await tester.pumpAndSettle();
      expect(monthList, findsOneWidget);

      // Switch to mobile week view: key should be anchored on days.first.
      container
          .read(calendarViewModeProvider.notifier)
          .setViewMode(CalendarViewMode.week);
      await tester.pumpAndSettle();
      final monday = DateTime(
        browse.year,
        browse.month,
        otherDay - (DateTime(browse.year, browse.month, otherDay).weekday - 1),
      );
      final weekOverview = find.byKey(
        PageStorageKey(
          'calendar-week-overview-${monday.millisecondsSinceEpoch}',
        ),
      );
      expect(weekOverview, findsOneWidget);
    },
  );

  r9TestWidgets(
    'narrow planning drawer ignores Escape while IME composing is active',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: false,
        initialQuery: const {'tab': '1', 'calview': 'week'},
        preferences: const {
          'calendar_view_mode': 'week',
          'r9_workspace_plan_open': true,
        },
      );
      await seedTodo(db, summary: 'Task A', dueDate: DateTime.now());
      await seedTodo(db, summary: 'Task B', dueDate: DateTime.now());
      await tester.pumpAndSettle();

      // Planning rail ListView carries a stable PageStorageKey.
      expect(
        find.byKey(const PageStorageKey<String>('calendar-planning-rail')),
        findsOneWidget,
      );

      final searchField = find.descendant(
        of: find.byType(R9PlanningPanel),
        matching: find.byType(TextField),
      );
      expect(searchField, findsOneWidget);
      await tester.tap(searchField);
      await tester.pump();

      final editable = tester.state<EditableTextState>(
        find.descendant(of: searchField, matching: find.byType(EditableText)),
      );
      editable.updateEditingValue(
        const TextEditingValue(
          text: 'nihao',
          selection: TextSelection.collapsed(offset: 5),
          composing: TextRange(start: 0, end: 5),
        ),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('calendar-planning-drawer')),
        findsOneWidget,
      );

      // Once IME composition commits (collapsed range), Escape dismisses.
      editable.updateEditingValue(
        const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange.empty,
        ),
      );
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('calendar-planning-drawer')),
        findsNothing,
      );
    },
  );
}
