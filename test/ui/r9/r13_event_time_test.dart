import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-2: opening a non-recurring event from Search must show its real start
/// and end time, not midnight of the event's day.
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

  r9TestWidgets('search-opened non-recurring event shows its real time span', (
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
    final calendar = (await db.select(db.calendars).get()).first;
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendar.id,
            summary: 'Morning sync',
            startDt: DateTime(2026, 1, 5, 10),
            endDt: DateTime(2026, 1, 5, 11),
          ),
        );
    await tester.pumpAndSettle();

    await openSearch(tester);
    await type(tester, 'Morning sync');
    await tester.tap(find.textContaining('Morning sync').last);
    await tester.pumpAndSettle();

    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(find.text('Jan 5 10:00–11:00'), findsOneWidget);
    expect(find.text('Jan 5 00:00–01:00'), findsNothing);
  });

  r9TestWidgets('recurring event occurrence still shows its occurrence time', (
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
    final calendar = (await db.select(db.calendars).get()).first;
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendar.id,
            summary: 'Daily standup',
            startDt: DateTime(2026, 1, 5, 10),
            endDt: DateTime(2026, 1, 5, 11),
            rrule: const Value('FREQ=DAILY;COUNT=7'),
          ),
        );
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    container
        .read(r9WorkspaceProvider.notifier)
        .openEvent(eventId, occurrenceStart: DateTime(2026, 1, 6, 10));
    await tester.pumpAndSettle();

    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(find.text('Jan 6 10:00–11:00'), findsOneWidget);
    expect(find.text('Jan 5 10:00–11:00'), findsNothing);
  });
}
