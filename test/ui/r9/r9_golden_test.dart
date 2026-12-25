import 'dart:io' show Platform;

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/action_projection_provider.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// Visual regression baselines for the load-bearing R9/R11 surfaces.
///
/// These use Flutter's built-in golden support (`matchesGoldenFile`), the
/// fixed test font and a frozen workspace clock, so a pixel change in the
/// palette, spacing or shell layout fails without needing a device.
/// Regenerate intentionally with:
///   flutter test --update-goldens test/ui/r9/r9_golden_test.dart
///
/// Baselines are kept per host OS because Skia text rasterization differs
/// between Windows and Linux. Other hosts fall back to the Linux baselines
/// until verified on that host.
String _golden(String name) {
  final host = Platform.isWindows ? 'windows' : 'linux';
  return 'goldens/$host/$name';
}

void main() {
  final fixedNow = DateTime(2026, 10, 5, 9, 30);

  Future<void> pumpToday(
    WidgetTester tester, {
    Map<String, Object> preferences = const {},
  }) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: preferences,
      overrides: [
        r9ClockProvider.overrideWith((ref) => fixedNow),
        actionDateProvider.overrideWith((ref) => fixedNow),
      ],
    );
    final calendarId = (await db.select(db.calendars).get()).first.id;
    await seedTodo(
      db,
      summary: 'Review launch checklist',
      dueDate: DateTime(2026, 10, 5),
      priority: 1,
    );
    await seedTodo(
      db,
      summary: 'Water the plants',
      dueDate: DateTime(2026, 10, 5),
    );
    await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calendarId,
            summary: 'Design review',
            startDt: DateTime(2026, 10, 5, 10),
            endDt: DateTime(2026, 10, 5, 11),
          ),
        );
    await tester.pumpAndSettle();
  }

  r9TestWidgets('Today desktop light warm-paper palette', (tester) async {
    await pumpToday(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(_golden('today_light_paper.png')),
    );
  });

  r9TestWidgets('Today desktop dark mist palette with blue accent', (
    tester,
  ) async {
    await pumpToday(
      tester,
      preferences: {
        'theme_mode': 'dark',
        'theme_style': 'mist',
        'theme_color': 'blue',
      },
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(_golden('today_dark_mist.png')),
    );
  });

  r9TestWidgets('Appearance settings desktop dark mist', (tester) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      preferences: {
        'theme_mode': 'dark',
        'theme_style': 'mist',
        'theme_color': 'blue',
      },
      initialQuery: const {'open': 'settings', 'section': 'appearance'},
      overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(_golden('appearance_dark_mist.png')),
    );
  });
}
