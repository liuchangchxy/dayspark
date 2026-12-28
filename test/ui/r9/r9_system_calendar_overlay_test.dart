import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/system_calendar_provider.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_system_calendar_service.dart';
import '../../support/r9_harness.dart';

/// R11 second batch: read-only system calendar overlay on the main calendar,
/// grouped calendar filter, read-only detail sheet, and the sync controls on
/// the system calendar settings page.
void main() {
  Future<void> pumpPhone(
    WidgetTester tester, {
    required FakeSystemCalendarService service,
    Map<String, Object> preferences = const {},
    Locale locale = const Locale('zh'),
    bool mirrorDisabled = true,
  }) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpR9App(
      tester,
      locale: locale,
      preferences: {'calendar_view_mode': 'month', ...preferences},
      overrides: [
        systemCalendarServiceProvider.overrideWithValue(service),
        if (!mirrorDisabled)
          systemCalendarMirrorDisabledProvider.overrideWithValue(false),
      ],
    );
    await tester.pumpAndSettle();
  }

  Future<void> openCalendar(WidgetTester tester) async {
    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
  }

  FakeSystemCalendarService makeService() {
    final service = FakeSystemCalendarService();
    service.addCalendar(id: 'work', name: 'Work');
    return service;
  }

  DateTime todayAt(int hour) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, hour);
  }

  r9TestWidgets('calendar overlay shows system events and filter groups them', (
    tester,
  ) async {
    final service = makeService();
    service.addEvent(
      calendarId: 'work',
      title: '系统会议',
      start: todayAt(10),
      end: todayAt(11),
      location: '会议室',
    );
    await pumpPhone(tester, service: service);
    await openCalendar(tester);

    expect(find.text('系统会议'), findsWidgets);

    // Open the grouped calendar filter from the header.
    await tester.tap(find.byIcon(Icons.filter_alt_outlined).first);
    await tester.pumpAndSettle();
    expect(find.text('DaySpark 日历'), findsOneWidget);
    expect(find.text('系统日历'), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);

    // Hide the Work system calendar via its switch.
    final workRow = find.ancestor(
      of: find.text('Work'),
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(of: workRow, matching: find.byType(R9Switch)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    expect(find.text('系统会议'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('tapping a system event opens read-only detail with open action', (
    tester,
  ) async {
    final service = makeService();
    service.addEvent(
      eventId: 'evt-42',
      calendarId: 'work',
      title: '系统会议',
      start: todayAt(10),
      end: todayAt(11),
      location: '会议室',
      notes: '带上电脑',
    );
    await pumpPhone(tester, service: service);
    await openCalendar(tester);

    await tester.tap(find.text('系统会议').last);
    await tester.pumpAndSettle();

    expect(find.text('只读'), findsOneWidget);
    expect(find.textContaining('系统日历事件'), findsOneWidget);
    expect(find.text('会议室'), findsOneWidget);
    expect(find.text('带上电脑'), findsOneWidget);

    await tester.tap(find.text('在系统日历中打开'));
    await tester.pumpAndSettle();
    expect(service.openedEventIds, ['evt-42']);
    expect(find.text('只读'), findsNothing);
  });

  r9TestWidgets('mapped dedicated calendar events do not render twice', (
    tester,
  ) async {
    final service = makeService();
    service.addCalendar(id: 'ded', name: 'DaySpark', isLocal: true);
    service.addEvent(
      eventId: 'linked-1',
      calendarId: 'ded',
      title: '已映射日程',
      start: todayAt(9),
      end: todayAt(10),
    );
    service.addEvent(
      eventId: 'orphan-1',
      calendarId: 'ded',
      title: '未映射日程',
      start: todayAt(14),
      end: todayAt(15),
    );
    await pumpPhone(
      tester,
      service: service,
      preferences: {'system_calendar_id': 'ded'},
    );
    final db = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    ).read(databaseProvider);
    await db
        .into(db.systemCalendarLinks)
        .insert(
          SystemCalendarLinksCompanion.insert(
            entityType: 'event',
            entityId: 1,
            systemCalendarId: 'ded',
            systemEventId: 'linked-1',
            snapshotStartMs: todayAt(9).millisecondsSinceEpoch,
            snapshotEndMs: todayAt(10).millisecondsSinceEpoch,
            lastSyncedAt: 1,
          ),
        );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    container.read(systemCalendarOverlayRevisionProvider.notifier).state++;
    await tester.pumpAndSettle();
    await openCalendar(tester);

    expect(find.text('已映射日程'), findsNothing);
    expect(find.text('未映射日程'), findsOneWidget);
  });

  r9TestWidgets('settings page enables sync and switches write-back mode', (
    tester,
  ) async {
    final service = makeService();
    service.writeAccess = SystemCalendarAccess.denied;
    await pumpPhone(
      tester,
      service: service,
      locale: const Locale('en'),
      mirrorDisabled: false,
    );
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System calendars').first);
    await tester.pumpAndSettle();

    final syncSwitch = find.byKey(
      const ValueKey('system-calendar:sync-enabled'),
    );
    expect(syncSwitch, findsOneWidget);
    await tester.tap(syncSwitch);
    await tester.pumpAndSettle();
    expect(service.requestWriteCalls, greaterThanOrEqualTo(1));
    // Permission is still denied: the switch stays off and a grant action is
    // offered instead of silently enabling a non-working sync.
    expect(find.byKey(const ValueKey('system-calendar:grant-write')), findsOneWidget);

    service.writeAccess = SystemCalendarAccess.granted;
    await tester.tap(find.byKey(const ValueKey('system-calendar:grant-write')));
    await tester.pumpAndSettle();
    expect(find.text('Write access granted'), findsNothing);

    await tester.tap(syncSwitch);
    await tester.pumpAndSettle();
    final modeRow = find.byKey(
      const ValueKey('system-calendar:mode-write_only'),
    );
    await tester.ensureVisible(modeRow);
    await tester.tap(modeRow);
    await tester.pumpAndSettle();

    // Enabling sync creates the dedicated local calendar and writes events.
    expect(service.calendars.any((c) => c.name == 'DaySpark' && c.isLocal), isTrue);
    expect(tester.takeException(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('system_calendar_sync_mode'), 'writeOnly');
  });
}
