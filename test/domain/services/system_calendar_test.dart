import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/domain/providers/system_calendar_provider.dart';
import 'package:dayspark/domain/services/system_calendar_service.dart';

class _FakeSystemCalendarService extends SystemCalendarService {
  _FakeSystemCalendarService({
    this.access = SystemCalendarAccess.granted,
    this.calendars = const [],
    this.events = const [],
  });

  SystemCalendarAccess access;
  List<ExternalCalendarInfo> calendars;
  List<ExternalCalendarEvent> events;
  int requestCalls = 0;

  @override
  Future<SystemCalendarAccess> checkAccess() async => access;

  @override
  Future<SystemCalendarAccess> requestAccess() async {
    requestCalls++;
    return access;
  }

  @override
  Future<List<ExternalCalendarInfo>> listCalendars() async => calendars;

  @override
  Future<List<ExternalCalendarEvent>> listEvents(
    DateTime start,
    DateTime end,
  ) async => [
    for (final event in events)
      if (event.end.isAfter(start) && event.start.isBefore(end)) event,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  final calendars = [
    const ExternalCalendarInfo(
      id: 'c1',
      name: 'Work',
      colorValue: 0xFF336699,
      accountName: 'me@example.com',
    ),
    const ExternalCalendarInfo(
      id: 'c2',
      name: 'Family',
      colorValue: 0xFF993366,
    ),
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

  test('snapshot hides disabled calendars and keeps event colors', () async {
    SharedPreferences.setMockInitialValues({
      'system_calendar_disabled_ids': ['c2'],
    });
    final container = ProviderContainer(
      overrides: [
        systemCalendarServiceProvider.overrideWithValue(
          _FakeSystemCalendarService(calendars: calendars, events: events),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(systemCalendarSnapshotProvider, (_, __) {});
    addTearDown(sub.close);
    await pumpEventQueue();

    final snapshot = await container.read(systemCalendarSnapshotProvider.future);
    expect(snapshot.access, SystemCalendarAccess.granted);
    expect(snapshot.calendars, hasLength(2));
    expect(snapshot.events.map((e) => e.title), ['Standup']);
    expect(
      container
          .read(systemCalendarEnabledProvider.notifier)
          .isEnabled('c2'),
      isFalse,
    );

    await container
        .read(systemCalendarEnabledProvider.notifier)
        .setEnabled('c2', true);
    final refreshed = await container.read(
      systemCalendarSnapshotProvider.future,
    );
    expect(refreshed.events.map((e) => e.title), ['Standup', 'Dinner']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('system_calendar_disabled_ids'), isEmpty);
  });

  test('denied access returns no calendars or events', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        systemCalendarServiceProvider.overrideWithValue(
          _FakeSystemCalendarService(
            access: SystemCalendarAccess.denied,
            calendars: calendars,
            events: events,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(systemCalendarSnapshotProvider, (_, __) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    final snapshot = await container.read(systemCalendarSnapshotProvider.future);
    expect(snapshot.access, SystemCalendarAccess.denied);
    expect(snapshot.calendars, isEmpty);
    expect(snapshot.events, isEmpty);
  });

  test('loadSystemCalendarBusy returns enabled events only', () async {
    SharedPreferences.setMockInitialValues({
      'system_calendar_disabled_ids': ['c2'],
    });
    final container = ProviderContainer(
      overrides: [
        systemCalendarServiceProvider.overrideWithValue(
          _FakeSystemCalendarService(calendars: calendars, events: events),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(systemCalendarEnabledProvider, (_, __) {});
    addTearDown(sub.close);
    await pumpEventQueue();

    final busyProvider = FutureProvider(
      (ref) => loadSystemCalendarBusy(
        ref,
        today,
        today.add(const Duration(days: 1)),
      ),
    );
    final busy = await container.read(busyProvider.future);
    expect(busy, hasLength(1));
    expect(busy.single.start, events.first.start);
    expect(busy.single.end, events.first.end);
  });

  test('unsupported access is reported without throwing', () async {
    final service = _FakeSystemCalendarService(
      access: SystemCalendarAccess.unsupported,
    );
    expect(await service.checkAccess(), SystemCalendarAccess.unsupported);
  });
}
