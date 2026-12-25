import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/todo_defaults_provider.dart';
import 'package:dayspark/domain/providers/todos_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('defaultReminderFor', () {
    final now = DateTime(2026, 12, 25, 10);
    test('null when off, no anchor, or out of range', () {
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 26),
          minutesOfDay: null,
          now: now,
        ),
        isNull,
      );
      expect(
        defaultReminderFor(anchor: null, minutesOfDay: 540, now: now),
        isNull,
      );
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 26),
          minutesOfDay: 1440,
          now: now,
        ),
        isNull,
      );
    });
    test('same-day time in the future is returned, past is dropped', () {
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 25, 15),
          minutesOfDay: 9 * 60,
          now: now,
        ),
        isNull,
      );
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 25, 15),
          minutesOfDay: 11 * 60,
          now: now,
        ),
        DateTime(2026, 12, 25, 11),
      );
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 25, 15),
          minutesOfDay: 9 * 60 + 30,
          now: now,
        ),
        isNull,
      );
      expect(
        defaultReminderFor(
          anchor: DateTime(2026, 12, 26),
          minutesOfDay: 9 * 60,
          now: now,
        ),
        DateTime(2026, 12, 26, 9),
      );
    });
  });

  group('subtask auto-complete parent', () {
    late AppDatabase db;
    late ProviderContainer container;
    late int parentId;
    late int firstId;
    late int secondId;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [databaseProvider.overrideWithValue(db)],
      );
      final cal = await db
          .into(db.calendars)
          .insert(CalendarsCompanion.insert(name: 'Personal'));
      parentId = await db
          .into(db.todos)
          .insert(TodosCompanion.insert(calendarId: cal, summary: 'Parent'));
      firstId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: cal,
              summary: 'First',
              parentId: Value(parentId),
            ),
          );
      secondId = await db
          .into(db.todos)
          .insert(
            TodosCompanion.insert(
              calendarId: cal,
              summary: 'Second',
              parentId: Value(parentId),
            ),
          );
      await container.read(autoCompleteParentProvider.notifier).set(true);
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<String> status(int id) async => (await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle()).status;

    test(
      'finishing the last subtask completes the parent; reopening restores it',
      () async {
        final toggle = container.read(toggleTodoProvider);
        await toggle(id: firstId, isCompleted: true);
        expect(await status(parentId), 'NEEDS-ACTION');
        await toggle(id: secondId, isCompleted: true);
        expect(await status(parentId), 'COMPLETED');
        expect(await status(secondId), 'COMPLETED');

        await toggle(id: secondId, isCompleted: false);
        expect(await status(parentId), 'NEEDS-ACTION');
      },
    );

    test('preference off leaves the parent alone', () async {
      await container.read(autoCompleteParentProvider.notifier).set(false);
      final toggle = container.read(toggleTodoProvider);
      await toggle(id: firstId, isCompleted: true);
      await toggle(id: secondId, isCompleted: true);
      expect(await status(parentId), 'NEEDS-ACTION');
    });

    test('a parent completed by the user before is not reopened', () async {
      final toggle = container.read(toggleTodoProvider);
      await toggle(id: parentId, isCompleted: true);
      await toggle(id: firstId, isCompleted: true);
      await toggle(id: secondId, isCompleted: true);
      await toggle(id: secondId, isCompleted: false);
      expect(await status(parentId), 'COMPLETED');
    });
  });
}
