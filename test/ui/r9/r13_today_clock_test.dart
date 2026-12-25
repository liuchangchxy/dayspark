import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/action_projection_provider.dart';
import 'package:dayspark/ui/r9/composer_draft.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/format.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// R13 P1-1 / P1-8: "today" has one source (`r9ClockProvider`), and the
/// remembered workspace browse date must follow a real midnight rollover only
/// when the user had not browsed to another day.
void main() {
  final now = DateTime(2026, 12, 26, 23, 50);
  final today = DateTime(now.year, now.month, now.day);
  final tomorrow = DateTime(today.year, today.month, today.day + 1);
  final day1 = today;
  final day2 = tomorrow;
  final clock = StateProvider<DateTime>((ref) => now);
  final pinnedClock = StateProvider<DateTime>((ref) => now);

  Future<void> seedEvent(
    AppDatabase db, {
    required String summary,
    required DateTime start,
    required DateTime end,
  }) async {
    final cal = (await db.select(db.calendars).get()).first.id;
    await db.into(db.events).insert(
          EventsCompanion.insert(
            calendarId: cal,
            summary: summary,
            startDt: start,
            endDt: end,
          ),
        );
  }

  r9TestWidgets('midnight advances today projection, hides yesterday from timeline and clears Now', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('zh'),
      desktop: true,
      overrides: [
        clock,
        r9ClockProvider.overrideWith((ref) => ref.watch(pinnedClock)),
      ],
    );
    await seedEvent(
      db,
      summary: '今日旧日程',
      start: DateTime(today.year, today.month, today.day, 0, 0),
      end: DateTime(today.year, today.month, today.day, 23, 59),
    );
    await seedEvent(
      db,
      summary: '昨日回访',
      start: DateTime(today.year, today.month, today.day, 9),
      end: DateTime(today.year, today.month, today.day, 10),
    );
    await seedEvent(
      db,
      summary: '今日站会',
      start: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 14),
      end: DateTime(tomorrow.year, tomorrow.month, tomorrow.day, 15),
    );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TodayPage)),
    );
    expect(
      container.read(actionProjectionProvider).valueOrNull?.events.map((e) => e.title),
      containsAll(['昨日回访', '今日旧日程']),
    );
    expect(find.textContaining('正在进行'), findsWidgets);
    expect(find.text('今日旧日程'), findsWidgets);

    // Cross midnight without restarting the app; the shell ticker writes the
    // same shared clock provider. Explicitly pin the clock for this frame,
    // since the shell's 30s ticker also writes real wall time.
    container.read(pinnedClock.notifier).state = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      0,
      32,
    );
    await tester.pump();

    final tomorrowEvents = container
        .read(actionProjectionProvider)
        .valueOrNull
        ?.events
        .map((e) => e.title)
        .toList();
    expect(tomorrowEvents, contains('今日站会'));
    expect(tomorrowEvents, isNot(contains('昨日回访')));
    // The timeline must not show yesterday's clipped 00:00 block or a stale
    // "正在进行" now card; the new day's 14:00 event is the next agenda item.
    expect(find.text('正在进行'), findsNothing);
  });

  test('browse date follows midnight only when it was the old today', () async {
    SharedPreferences.setMockInitialValues({
      'r9_workspace_browse': day1.millisecondsSinceEpoch,
      'r9_workspace_rail': day1.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
    });
    final container = ProviderContainer(
      overrides: [
        r9ClockProvider.overrideWith(
          (ref) => DateTime(today.year, today.month, today.day, 23, 50),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(r9WorkspaceProvider.notifier);
    // Wait for _restore() to load persisted preferences.
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      if (container.read(r9WorkspaceProvider).browseDate == day1) break;
    }
    expect(container.read(r9WorkspaceProvider).browseDate, day1);

    container.read(r9ClockProvider.notifier).state = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      0,
      32,
    );
    expect(container.read(r9WorkspaceProvider).browseDate, day2);
    expect(container.read(r9WorkspaceProvider).railStart, day1);
  });

  test('explicitly browsed date stays put across midnight', () async {
    // Simulate a user who at 23:50 on day X explicitly browsed to an earlier
    // day, then crossed midnight without making a new selection.
    final custom = r9AddDays(today, -2);
    SharedPreferences.setMockInitialValues({
      'r9_workspace_browse': custom.millisecondsSinceEpoch,
      'r9_workspace_rail': r9AddDays(custom, -1).millisecondsSinceEpoch,
    });
    final pinned = StateProvider<DateTime>(
      (ref) => DateTime(today.year, today.month, today.day, 23, 50),
    );
    final container = ProviderContainer(
      overrides: [r9ClockProvider.overrideWith((ref) => ref.watch(pinned))],
    );
    addTearDown(container.dispose);
    container.read(r9WorkspaceProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await pumpEventQueue();
    expect(container.read(r9WorkspaceProvider).browseDate, custom);

    // Midnight passes while the user keeps the same explicitly browsed day.
    container.read(pinned.notifier).state = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      0,
      32,
    );
    expect(container.read(r9WorkspaceProvider).browseDate, custom);
  });

  test('cold start returns a yesterday-saved browse date to today, keeps older dates', () async {
    Future<DateTime> restoreBrowse(DateTime saved) async {
      SharedPreferences.setMockInitialValues({
        'r9_workspace_browse': saved.millisecondsSinceEpoch,
        'r9_workspace_rail': saved.subtract(const Duration(days: 1)).millisecondsSinceEpoch,
      });
      final container = ProviderContainer(
        overrides: [
          r9ClockProvider.overrideWith(
            (ref) => DateTime(today.year, today.month, today.day, 0, 32),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.read(r9WorkspaceProvider.notifier);
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
        if (container.read(r9WorkspaceProvider).browseDate != today) break;
      }
      return container.read(r9WorkspaceProvider).browseDate;
    }

    final yesterday = r9AddDays(today, -1);
    final older = r9AddDays(today, -2);
    expect(await restoreBrowse(yesterday), today);
    expect(await restoreBrowse(older), older);
  });

  test('actionDateProvider keeps both overrideWith and state seams', () {
    final fixed = DateTime(2026, 10, 6);
    final container = ProviderContainer(
      overrides: [actionDateProvider.overrideWith((ref) => fixed)],
    );
    addTearDown(container.dispose);
    expect(container.read(actionDateProvider), fixed);
    final next = DateTime(2026, 10, 7);
    container.read(actionDateProvider.notifier).state = next;
    expect(container.read(actionDateProvider), next);
  });

  r9TestWidgets('desktop todo header and composer anchor follow midnight to today', (
    tester,
  ) async {
    final pinned = StateProvider<DateTime>((ref) => now);
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      desktop: true,
      overrides: [
        clock,
        r9ClockProvider.overrideWith((ref) => ref.watch(pinned)),
      ],
    );
    await tester.tap(find.text('待办').last);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);
    expect(find.text(r9Md(today)), findsWidgets);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(TodoPage)),
    );
    // `_seed` rounds up the next half hour from DateTime.now(), so assert the
    // *date* that anchors the draft, not the wall-clock minute.
    await tester.tap(find.byType(R9ComposerBar).last);
    await tester.pumpAndSettle();
    var draft = container.read(r9ComposerProvider)!;
    expect(r9Day(draft.eventStart!), today);
    container.read(r9ComposerProvider.notifier).close();
    await tester.pumpAndSettle();

    container.read(pinned.notifier).state = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      0,
      32,
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(container.read(r9WorkspaceProvider).browseDate, tomorrow);
    expect(find.text(r9Md(tomorrow)), findsWidgets);
    expect(find.text(r9Md(today)), findsNothing);

    await tester.tap(find.byType(R9ComposerBar).last);
    await tester.pumpAndSettle();
    draft = container.read(r9ComposerProvider)!;
    expect(r9Day(draft.eventStart!), tomorrow);
  });

  r9TestWidgets('deselected browse date stays in desktop todo header across midnight', (
    tester,
  ) async {
    final chosen = r9AddDays(today, -2);
    final pinned = StateProvider<DateTime>((ref) => now);
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      desktop: true,
      overrides: [
        clock,
        r9ClockProvider.overrideWith((ref) => ref.watch(pinned)),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TodayPage)),
    );
    container.read(r9WorkspaceProvider.notifier)
      ..setBrowseDate(chosen)
      ..setView(R9View.todo);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);
    expect(find.text(r9Md(chosen)), findsWidgets);

    container.read(pinned.notifier).state = DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      0,
      32,
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(container.read(r9WorkspaceProvider).browseDate, chosen);
    expect(find.text(r9Md(chosen)), findsWidgets);
    expect(find.text(r9Md(tomorrow)), findsNothing);
  });
}
