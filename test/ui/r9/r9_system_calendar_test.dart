import 'package:dayspark/domain/providers/system_calendar_provider.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';
import 'package:dayspark/ui/r9/pages/system_calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

class _FakeSystemCalendarService extends SystemCalendarService {
  _FakeSystemCalendarService({
    required this.access,
    required this.calendars,
    required this.events,
  });

  SystemCalendarAccess access;
  final List<ExternalCalendarInfo> calendars;
  final List<ExternalCalendarEvent> events;

  @override
  Future<SystemCalendarAccess> checkAccess() async => access;

  @override
  Future<SystemCalendarAccess> requestAccess() async {
    access = SystemCalendarAccess.granted;
    return access;
  }

  @override
  Future<List<ExternalCalendarInfo>> listCalendars() async => calendars;

  @override
  Future<List<ExternalCalendarEvent>> listEvents(
    DateTime start,
    DateTime end,
  ) async => events;
}

void main() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final calendars = [
    const ExternalCalendarInfo(id: 'c1', name: 'Work', colorValue: 0xFF336699),
    const ExternalCalendarInfo(id: 'c2', name: 'Family', colorValue: 0xFF993366),
  ];
  final events = [
    ExternalCalendarEvent(
      id: 'e1',
      eventId: 'e1',
      calendarId: 'c1',
      title: 'Standup',
      start: today.add(const Duration(hours: 10)),
      end: today.add(const Duration(hours: 11)),
      allDay: false,
    ),
    ExternalCalendarEvent(
      id: 'e2',
      eventId: 'e2',
      calendarId: 'c2',
      title: 'Dinner',
      start: today.add(const Duration(hours: 19)),
      end: today.add(const Duration(hours: 20)),
      allDay: false,
    ),
  ];

  r9TestWidgets('lists system calendars and filters hidden ones', (
    tester,
  ) async {
    final service = _FakeSystemCalendarService(
      access: SystemCalendarAccess.granted,
      calendars: calendars,
      events: events,
    );
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'system_calendar_disabled_ids': ['c2']},
      overrides: [systemCalendarServiceProvider.overrideWithValue(service)],
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System calendars').first);
    await tester.pumpAndSettle();

    expect(find.byType(R9SystemCalendarPage), findsOneWidget);
    expect(find.text('Work'), findsOneWidget);
    expect(find.text('Family'), findsOneWidget);
    expect(find.text('Standup'), findsOneWidget);
    expect(find.text('Dinner'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('system-calendar:toggle:c2')));
    await tester.pumpAndSettle();
    expect(find.text('Dinner'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('requests read access from the not-determined state', (
    tester,
  ) async {
    final service = _FakeSystemCalendarService(
      access: SystemCalendarAccess.notDetermined,
      calendars: calendars,
      events: events,
    );
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: [systemCalendarServiceProvider.overrideWithValue(service)],
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System calendars').first);
    await tester.pumpAndSettle();

    expect(find.text('Read system calendars'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('system-calendar:grant')));
    await tester.pumpAndSettle();

    expect(find.text('Standup'), findsOneWidget);
    expect(find.text('Dinner'), findsOneWidget);
  });

  r9TestWidgets('shows the denied state without crashing', (tester) async {
    final service = _FakeSystemCalendarService(
      access: SystemCalendarAccess.denied,
      calendars: calendars,
      events: events,
    );
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: [systemCalendarServiceProvider.overrideWithValue(service)],
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System calendars').first);
    await tester.pumpAndSettle();

    expect(find.text('Calendar permission denied'), findsOneWidget);
    expect(find.text('Standup'), findsNothing);
  });
}
