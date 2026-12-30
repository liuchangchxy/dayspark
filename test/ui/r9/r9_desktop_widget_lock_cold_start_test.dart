import 'dart:async';

import 'package:dayspark/core/security/privacy_lock_store.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_entry.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import '../../support/r9_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('WidgetEngineController cold start reads persisted lock state before loading rows', () async {
    SharedPreferences.setMockInitialValues({
      privacyLockEnabledPrefKey: true,
      privacyLockLockedPrefKey: true,
    });
    final db = createTestDatabase();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await db.into(db.calendars).insert(CalendarsCompanion.insert(name: 'Main'));
    await seedTodo(db, summary: 'Private task', dueDate: DateTime.now());

    final controller = WidgetEngineController(
      instanceId: 'primary',
      db: db,
      container: container,
    );
    addTearDown(controller.dispose);

    final snapshot = await controller.loadSnapshot();
    expect(snapshot.locked, isTrue);
    expect(snapshot.today, isEmpty);
    expect(await controller.quickAdd('Blocked add'), isFalse);
  });

  test('WidgetEngineController cold start fails closed when lock state read throws', () async {
    SharedPreferences.setMockInitialValues({});
    final db = createTestDatabase();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await db.into(db.calendars).insert(CalendarsCompanion.insert(name: 'Main'));
    await seedTodo(db, summary: 'Private task', dueDate: DateTime.now());

    final controller = WidgetEngineController(
      instanceId: 'primary',
      db: db,
      container: container,
      readInitialLocked: () async => throw StateError('prefs unavailable'),
    );
    addTearDown(controller.dispose);

    final snapshot = await controller.loadSnapshot();
    expect(snapshot.locked, isTrue);
    expect(snapshot.today, isEmpty);
  });

  test('WidgetEngineController waits for lock check and respects earlier host setLocked', () async {
    SharedPreferences.setMockInitialValues({});
    final db = createTestDatabase();
    final container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await db.into(db.calendars).insert(CalendarsCompanion.insert(name: 'Main'));
    await seedTodo(db, summary: 'Visible task', dueDate: DateTime.now());

    final completer = Completer<bool>();
    final controller = WidgetEngineController(
      instanceId: 'primary',
      db: db,
      container: container,
      readInitialLocked: () => completer.future,
    );
    controller.attachChannel();
    addTearDown(controller.dispose);

    var completed = false;
    final pending = controller.loadSnapshot().then((snap) {
      completed = true;
      return snap;
    });
    await pumpEventQueue(times: 5);
    expect(completed, isFalse);

    // Host reports unlocked before slow disk read resolves with true.
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      desktopWidgetChannel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('setLocked', {'locked': false}),
      ),
      (_) {},
    );
    completer.complete(true);
    final snapshot = await pending;
    expect(snapshot.locked, isFalse);
    expect(snapshot.today.map((r) => r.summary), contains('Visible task'));
  });
}
