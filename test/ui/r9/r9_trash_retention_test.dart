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

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(kTrashRetentionDaysPrefKey), 7);
    final remaining = (await db.select(db.todos).get()).map((t) => t.id);
    expect(remaining, [recentId]);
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
