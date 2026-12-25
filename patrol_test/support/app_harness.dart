import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:patrol/patrol.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/infrastructure/platform/notification_service.dart';
import 'package:dayspark/main.dart';

/// Boots the shipped app graph on a real device with an in-memory Drift
/// database, so each Patrol scenario starts clean and never leaks rows into
/// the next run while still exercising the real widgets and native plugins.
Future<AppDatabase> launchDaySpark(PatrolIntegrationTester $) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.clear();
  await prefs.setString('app_locale', 'en');
  // First-run onboarding is covered by widget tests; these native flows start
  // on the workspace like an install that already saw the guide.
  await prefs.setBool('r9_onboarding_seen', true);

  // Same pre-condition as `main()`: timezone data must be ready before the
  // reminder reconciler schedules anything through the real plugin.
  await NotificationService.ensureTimeZoneInitialized();

  final db = AppDatabase.forTesting(NativeDatabase.memory());
  await db
      .into(db.calendars)
      .insert(
        CalendarsCompanion.insert(
          name: 'Personal',
          color: const Value('#5F7183'),
          isDefault: const Value(true),
        ),
      );

  await $.pumpWidget(
    ProviderScope(
      overrides: [databaseProvider.overrideWithValue(db)],
      child: const DaySparkApp(),
    ),
  );
  await $.pumpAndSettle();

  // The shipped app asks for notification permission from
  // NotificationService.init(). Grant it through the real system dialog on
  // first launch; later runs may already have the permission. Slow CI
  // emulators can take more than four seconds to show the native dialog after
  // the Flutter frame settles, so wait long enough to see it before giving up.
  if (await $.platform.mobile.isPermissionDialogVisible(
    timeout: const Duration(seconds: 15),
  )) {
    await $.platform.mobile.grantPermissionWhenInUse();
    await $.pumpAndSettle();
  }
  return db;
}
