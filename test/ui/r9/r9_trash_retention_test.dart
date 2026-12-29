import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/trash_retention_provider.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('trash settings shows retention choices and applies a shorter '
      'retention immediately', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'trash'},
    );
    final oldId = await seedTodo(db, summary: 'Old trash');
    final recentId = await seedTodo(db, summary: 'Recent trash');
    final now = DateTime.now();
    await (db.update(db.todos)..where((t) => t.id.equals(oldId))).write(
      TodosCompanion(
        deletedAt: Value(now.subtract(const Duration(days: 8))),
      ),
    );
    await (db.update(db.todos)..where((t) => t.id.equals(recentId))).write(
      TodosCompanion(
        deletedAt: Value(now.subtract(const Duration(days: 2))),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Auto-clean'), findsOneWidget);
    expect(find.text('7d'), findsOneWidget);
    expect(find.text('30d'), findsOneWidget);
    expect(find.text('90d'), findsOneWidget);
    expect(find.text('Never'), findsOneWidget);

    await tester.tap(find.text('7d'));
    await tester.pumpAndSettle();

    // Shortening with expired items must confirm before writing or purging.
    expect(find.text('Shorten auto-clean period'), findsOneWidget);
    expect(find.textContaining('1 expired items'), findsOneWidget);
    expect(find.textContaining('synced devices'), findsOneWidget);

    // Cancel keeps the previous retention and leaves all items untouched.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kTrashRetentionDaysPrefKey), isNull);
    expect((await db.select(db.todos).get()).map((t) => t.id), containsAll([oldId, recentId]));

    // Confirm applies the shorter retention and purges only expired items.
    await tester.tap(find.text('7d'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm & clean'));
    await tester.pumpAndSettle();

    prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kTrashRetentionDaysPrefKey), 7);
    final remaining = (await db.select(db.todos).get()).map((t) => t.id);
    expect(remaining, [recentId]);
  });

  r9TestWidgets('trash settings supports search, type filter and batch actions', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      desktop: true,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'trash'},
    );
    final calId = (await db.select(db.calendars).get()).first.id;
    final todoA = await seedTodo(db, summary: 'Alpha report');
    final todoB = await seedTodo(db, summary: 'Beta notes');
    final todoMissingCal = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: 99999,
            summary: 'Orphan calendar todo',
            deletedAt: Value(DateTime.now().subtract(const Duration(days: 1))),
          ),
        );
    final eventA = await db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: 'Alpha meeting',
            startDt: DateTime(2026, 6, 10, 9),
            endDt: DateTime(2026, 6, 10, 10),
            deletedAt: Value(DateTime.now().subtract(const Duration(days: 1))),
          ),
        );
    final now = DateTime.now();
    for (final id in [todoA, todoB]) {
      await (db.update(db.todos)..where((t) => t.id.equals(id))).write(
        TodosCompanion(deletedAt: Value(now.subtract(const Duration(days: 1)))),
      );
    }
    await tester.pumpAndSettle();

    // Filter by Events.
    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha meeting'), findsOneWidget);
    expect(find.text('Alpha report'), findsNothing);

    // Filter back to All and search "Alpha".
    await tester.tap(find.text('All'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('trash:search')), 'Alpha');
    await tester.pumpAndSettle();
    expect(find.text('Alpha report'), findsOneWidget);
    expect(find.text('Alpha meeting'), findsOneWidget);
    expect(find.text('Beta notes'), findsNothing);

    // Multi-select all visible ("Alpha report" + "Alpha meeting") and batch restore.
    await tester.tap(find.byKey(const ValueKey('trash:select-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trash:select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trash:batch-restore')));
    await tester.pumpAndSettle();

    final restoredTodo =
        await (db.select(db.todos)..where((t) => t.id.equals(todoA))).getSingle();
    final restoredEvent =
        await (db.select(db.events)..where((e) => e.id.equals(eventA))).getSingle();
    expect(restoredTodo.deletedAt, isNull);
    expect(restoredEvent.deletedAt, isNull);

    // Clear search, select remaining items (todoB + todoMissingCal), batch delete.
    await tester.tap(find.byKey(const ValueKey('trash:search-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trash:select-toggle')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trash:select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trash:batch-delete')));
    await tester.pumpAndSettle();
    expect(find.text('Delete selected items'), findsOneWidget);
    await tester.tap(find.text('Delete selected').last);
    await tester.pumpAndSettle();

    final remainingTodos = await (db.select(db.todos)
          ..where((t) => t.id.isIn([todoB, todoMissingCal])))
        .get();
    expect(remainingTodos, isEmpty);
  });

  r9TestWidgets('trash settings persists the never option', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      initialQuery: const {'open': 'settings', 'section': 'trash'},
    );
    final oldId = await seedTodo(db, summary: 'Ancient trash');
    await (db.update(db.todos)..where((t) => t.id.equals(oldId))).write(
      TodosCompanion(
        deletedAt: Value(DateTime.now().subtract(const Duration(days: 400))),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Never'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kTrashRetentionDaysPrefKey), 0);
    final rows = await db.select(db.todos).get();
    expect(rows.map((t) => t.id), [oldId]);
  });
}
