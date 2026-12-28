import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/detail_page.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-5 (P1-6 / P1-7): the English desktop calendar header must not overflow
/// with an event detail open, and the phone header uses the compact date so
/// the month / day title is never ellipsised on a 420px screen.
void main() {
  r9TestWidgets('English calendar header does not overflow with event detail', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: const {'calendar_view_mode': 'month'},
    );
    final calendar = (await db.select(db.calendars).get()).first;
    final eventId = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendar.id,
            summary: 'Design review',
            startDt: DateTime(2026, 12, 25, 14),
            endDt: DateTime(2026, 12, 25, 15),
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Calendar').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    container.read(r9WorkspaceProvider.notifier).openEvent(eventId);
    await tester.pumpAndSettle();
    expect(find.byType(R9DetailPane), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('phone calendar header shows the whole compact date', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: const {'calendar_view_mode': 'month'},
    );
    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);

    final now = DateTime.now();
    final compact = '${now.year}年${now.month}月';
    final title = find.text(compact);
    expect(title, findsOneWidget);
    final paragraph = tester.renderObject<RenderParagraph>(title);
    expect(
      paragraph.didExceedMaxLines,
      isFalse,
      reason: 'The compact phone date must be shown whole, not ellipsised',
    );
    expect(tester.takeException(), isNull);
  });
}
