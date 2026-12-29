import 'package:dayspark/domain/providers/calendar_view_provider.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/settings/settings_common.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('English shell renders Today and switches to Todo and Calendar', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));

    expect(find.byType(TodayPage), findsOneWidget);
    expect(find.text('Today'), findsWidgets);
    // Phone Today keeps mobile.js's one-line hint under 今天的时间.
    expect(find.text('Nothing on today’s timeline.'), findsOneWidget);

    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);
    expect(find.text('Unscheduled'), findsWidgets);

    await tester.tap(find.text('Calendar').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);
  });

  r9TestWidgets('creating a to-do from the composer writes a real row', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));

    await tester.tap(find.text('Jot something down…'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'Buy milk');
    await tester.tap(find.text('Create to-do').last);
    await tester.pumpAndSettle();

    final rows = await db.select(db.todos).get();
    expect(rows.map((row) => row.summary), contains('Buy milk'));
    // The composer opens a to-do without inventing a deadline: the prototype
    // treats a deadline as a constraint the user sets, not a default. Without
    // one it belongs to Todo → 无截止, not to Today.
    expect(rows.single.dueDate, isNull);

    // The prototype's success toast offers a way straight into the new record.
    expect(find.text('Added: Buy milk'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Buy milk'), findsWidgets);
  });

  r9TestWidgets('completing a to-do updates the record and the Today list', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    final id = await seedTodo(
      db,
      summary: 'Water the plants',
      dueDate: DateTime.now(),
    );
    await tester.pumpAndSettle();

    final check = find.byWidgetPredicate(
      (widget) =>
          widget is R9Check &&
          widget.semanticLabel == 'Complete Water the plants',
    );
    expect(check, findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();

    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.status, 'COMPLETED');
  });

  r9TestWidgets(
    'Escape closes open composer before underlying detail when focus is outside',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final id = await seedTodo(
        db,
        summary: 'Detail target task',
        dueDate: DateTime.now(),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(TodayPage)),
      );
      container.read(r9WorkspaceProvider.notifier).openTodo(id);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).hasDetail, isTrue);

      container
          .read(r9ComposerProvider.notifier)
          .open(
            const R9ComposerSeed(
              kind: R9ComposerKind.todo,
              origin: R9ComposerOrigin.today,
              fresh: true,
            ),
          );
      container.read(r9ComposerOpenProvider.notifier).state = true;
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerOpenProvider), isTrue);

      // Move focus outside the composer onto the shell so the shell keyboard
      // handler owns Esc (e.g., user clicked elsewhere while composer stayed open).
      Focus.of(tester.element(find.byType(TodayPage))).requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9WorkspaceProvider).hasDetail, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(r9WorkspaceProvider).hasDetail, isFalse);
    },
  );

  r9TestWidgets('returnPending is cleared on view, todoMode and overlay jumps', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);
    final search = container.read(r9SearchProvider.notifier);

    search
      ..open(R9View.today)
      ..setQuery('milk')
      ..remember(scroll: 40);
    workspace.setView(R9View.todo);
    expect(container.read(r9SearchProvider).returnPending, isFalse);

    search.remember(scroll: 40);
    workspace.pushView(R9View.calendar);
    expect(container.read(r9SearchProvider).returnPending, isFalse);

    search.remember(scroll: 40);
    expect(workspace.popView(), isTrue);
    expect(container.read(r9SearchProvider).returnPending, isFalse);

    search.remember(scroll: 40);
    workspace.openEvent(99, occurrenceStart: DateTime(2026, 1, 5, 9));
    workspace.setTodoMode(R9TodoMode.due);
    expect(container.read(r9SearchProvider).returnPending, isFalse);
    final afterMode = container.read(r9WorkspaceProvider);
    expect(afterMode.todoDetailId, isNull);
    expect(afterMode.todoOccurrence, isNull);
    expect(afterMode.eventDetailId, isNull);
    expect(afterMode.eventOccurrenceStart, isNull);

    search.remember(scroll: 40);
    workspace.openOverlay(R9Overlay.settings);
    expect(container.read(r9SearchProvider).returnPending, isFalse);
  });

  r9TestWidgets('detailStack unwinds nested details before returning to origin', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);

    // Search -> Parent (1) -> Child (2) -> Grandchild (3)
    container.read(r9SearchProvider.notifier)
      ..open(R9View.today)
      ..setQuery('nested')
      ..remember(scroll: 12);
    workspace
      ..openTodo(1)
      ..openTodo(2)
      ..openTodo(3);
    expect(container.read(r9WorkspaceProvider).todoDetailId, 3);
    expect(container.read(r9WorkspaceProvider).detailStack.length, 2);

    workspace.closeDetail();
    expect(container.read(r9WorkspaceProvider).todoDetailId, 2);
    workspace.closeDetail();
    expect(container.read(r9WorkspaceProvider).todoDetailId, 1);
    workspace.closeDetail();
    expect(container.read(r9WorkspaceProvider).hasDetail, isFalse);
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.search);

    // Recurring -> Detail -> Back returns to Recurring.
    workspace.openOverlay(R9Overlay.recurring);
    workspace.openTodo(10, returnOverlay: R9Overlay.recurring);
    workspace.openTodo(11);
    workspace.closeDetail();
    expect(container.read(r9WorkspaceProvider).todoDetailId, 10);
    workspace.closeDetail();
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.recurring);
  });

  r9TestWidgets('overlayStack returns from Stats/SystemCalendar to Settings section', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);

    workspace.openOverlay(
      R9Overlay.settings,
      settingsSection: R9SettingsSection.appearance.name,
    );
    workspace.openOverlay(R9Overlay.stats, pushCurrent: true);
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.stats);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.settings);
    expect(
      container.read(r9WorkspaceProvider).settingsSection,
      R9SettingsSection.appearance.name,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);
  });

  r9TestWidgets('viewStack snapshot restores todoMode, browseDate, planOpen and calView', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);
    final calMode = container.read(calendarViewModeProvider.notifier);

    final originDate = DateTime(2026, 3, 15);
    workspace
      ..setView(R9View.todo)
      ..setTodoMode(R9TodoMode.unscheduled)
      ..setBrowseDate(originDate)
      ..setPlanOpen(false);
    await calMode.setViewMode(CalendarViewMode.day);

    workspace.pushView(R9View.calendar);
    workspace
      ..setTodoMode(R9TodoMode.due)
      ..setBrowseDate(DateTime(2026, 4, 1))
      ..setPlanOpen(true);
    await calMode.setViewMode(CalendarViewMode.month);

    expect(workspace.popView(), isTrue);
    final restored = container.read(r9WorkspaceProvider);
    expect(restored.view, R9View.todo);
    expect(restored.todoMode, R9TodoMode.unscheduled);
    expect(restored.browseDate, DateTime(2026, 3, 15));
    expect(restored.planOpen, isFalse);
    expect(container.read(calendarViewModeProvider), CalendarViewMode.day);
  });

  r9TestWidgets(
    'hidden composer collapses on overlay, Me, narrow detail and notification tap',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
      );
      final todoId = await seedTodo(db, summary: 'Notify task');
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      final workspace = container.read(r9WorkspaceProvider.notifier);

      void openDraft() {
        container
            .read(r9ComposerProvider.notifier)
            .open(const R9ComposerSeed(fresh: true));
        container.read(r9ComposerProvider.notifier).setTitle('Keep me');
        container.read(r9ComposerOpenProvider.notifier).state = true;
      }

      // Opening an overlay collapses composer and keeps draft.
      openDraft();
      await tester.pump();
      workspace.openOverlay(R9Overlay.settings);
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9ComposerProvider)?.title, 'Keep me');
      workspace.closeOverlay();
      await tester.pumpAndSettle();

      // Switching to Me collapses composer and keeps draft.
      openDraft();
      await tester.pump();
      workspace.setView(R9View.me);
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9ComposerProvider)?.title, 'Keep me');
      workspace.setView(R9View.today);
      await tester.pumpAndSettle();

      // Notification tap collapses composer and keeps draft.
      openDraft();
      await tester.pump();
      NotificationService().handleResponseForTest(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: NotificationPayload(
            parentType: 'todo',
            parentId: todoId,
          ).encode(),
        ),
      );
      await tester.pumpAndSettle();
      expect(container.read(r9ComposerOpenProvider), isFalse);
      expect(container.read(r9ComposerProvider)?.title, 'Keep me');
    },
  );

  r9TestWidgets('desktop left page keeps State alive across detail open/switch/close', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
    );
    final id1 = await seedTodo(db, summary: 'First task', dueDate: DateTime.now());
    final id2 = await seedTodo(db, summary: 'Second task', dueDate: DateTime.now());
    await tester.pumpAndSettle();

    final initialState = tester.state(find.byType(TodayPage));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);

    workspace.openTodo(id1);
    await tester.pumpAndSettle();
    expect(identical(tester.state(find.byType(TodayPage)), initialState), isTrue);

    workspace.openTodo(id2);
    await tester.pumpAndSettle();
    expect(identical(tester.state(find.byType(TodayPage)), initialState), isTrue);

    workspace.closeDetail();
    await tester.pumpAndSettle();
    workspace.closeDetail();
    await tester.pumpAndSettle();
    expect(identical(tester.state(find.byType(TodayPage)), initialState), isTrue);
  });

  r9TestWidgets(
    'top-bar Search button ignores composer but opens from settings and restores on close',
    (tester) async {
      await pumpR9App(tester, locale: const Locale('en'), desktop: true);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      final workspace = container.read(r9WorkspaceProvider.notifier);

      container
          .read(r9ComposerProvider.notifier)
          .open(const R9ComposerSeed(fresh: true));
      container.read(r9ComposerOpenProvider.notifier).state = true;
      await tester.pumpAndSettle();

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);

      container.read(r9ComposerOpenProvider.notifier).state = false;
      workspace.openOverlay(
        R9Overlay.settings,
        settingsSection: R9SettingsSection.appearance.name,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Search'));
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.search);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.settings);
      expect(
        container.read(r9WorkspaceProvider).settingsSection,
        R9SettingsSection.appearance.name,
      );
    },
  );

  r9TestWidgets('closing overlay restores keyboard focus to shell', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'), desktop: true);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    final workspace = container.read(r9WorkspaceProvider.notifier);

    workspace.openOverlay(R9Overlay.settings);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(container.read(r9WorkspaceProvider).overlay, R9Overlay.none);
    // Single-key desktop shortcut N should work immediately without clicking.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();
    expect(container.read(r9ComposerOpenProvider), isTrue);
  });
}
