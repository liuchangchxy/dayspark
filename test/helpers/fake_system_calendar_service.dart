import 'package:dayspark/domain/services/system_calendar_service.dart';

/// In-memory [SystemCalendarService] used by sync engine and UI tests.
///
/// Mirrors the native bridge contract: the dedicated “DaySpark” calendar is a
/// local calendar, events are keyed by numeric [ExternalCalendarEvent.eventId],
/// and deletes of already-missing events still succeed.
class FakeSystemCalendarService extends SystemCalendarService {
  FakeSystemCalendarService({
    this.access = SystemCalendarAccess.granted,
    this.writeAccess = SystemCalendarAccess.granted,
    List<ExternalCalendarInfo>? calendars,
  }) : calendars = [...?calendars];

  SystemCalendarAccess access;
  SystemCalendarAccess writeAccess;
  final List<ExternalCalendarInfo> calendars;
  final Map<String, ExternalCalendarEvent> events = {};

  int requestReadCalls = 0;
  int requestWriteCalls = 0;
  int createCalls = 0;
  int updateCalls = 0;
  int deleteCalls = 0;
  final List<String> openedEventIds = [];

  bool failCreate = false;
  bool failUpdate = false;
  bool failDelete = false;
  final Set<String> failCreateTitles = {};
  final List<int> getEventsByIdsBatchSizes = [];
  final List<String> targetedWriteCalendarIds = [];
  final List<String> targetedDeleteEventIds = [];

  int _nextCalendarId = 1;
  int _nextEventId = 1;

  ExternalCalendarInfo addCalendar({
    String? id,
    required String name,
    int colorValue = 0xFF336699,
    String? accountName,
    bool isLocal = false,
  }) {
    final info = ExternalCalendarInfo(
      id: id ?? 'cal-${_nextCalendarId++}',
      name: name,
      colorValue: colorValue,
      accountName: accountName,
      isLocal: isLocal,
    );
    calendars.add(info);
    return info;
  }

  ExternalCalendarEvent addEvent({
    String? eventId,
    required String calendarId,
    required String title,
    required DateTime start,
    required DateTime end,
    bool allDay = false,
    String? location,
    String? notes,
  }) {
    final numericId = eventId ?? 'evt-${_nextEventId++}';
    final event = ExternalCalendarEvent(
      id: '$numericId:${start.millisecondsSinceEpoch}',
      eventId: numericId,
      calendarId: calendarId,
      title: title,
      start: start,
      end: end,
      allDay: allDay,
      location: location,
      notes: notes,
    );
    events[numericId] = event;
    return event;
  }

  void removeEventExternally(String eventId) {
    events.remove(eventId);
  }

  void removeCalendarExternally(String calendarId) {
    calendars.removeWhere((calendar) => calendar.id == calendarId);
    events.removeWhere((_, event) => event.calendarId == calendarId);
  }

  ExternalCalendarEvent updateEventExternally(
    String eventId, {
    String? title,
    DateTime? start,
    DateTime? end,
    bool? allDay,
    String? location,
    String? notes,
  }) {
    final current = events[eventId]!;
    final updated = ExternalCalendarEvent(
      id: '${current.eventId}:${(start ?? current.start).millisecondsSinceEpoch}',
      eventId: current.eventId,
      calendarId: current.calendarId,
      title: title ?? current.title,
      start: start ?? current.start,
      end: end ?? current.end,
      allDay: allDay ?? current.allDay,
      location: location ?? current.location,
      notes: notes ?? current.notes,
    );
    events[eventId] = updated;
    return updated;
  }

  List<ExternalCalendarEvent> eventsInCalendar(String calendarId) => [
    for (final event in events.values)
      if (event.calendarId == calendarId) event,
  ];

  @override
  Future<SystemCalendarAccess> checkAccess() async => access;

  @override
  Future<SystemCalendarAccess> requestAccess() async {
    requestReadCalls++;
    return access;
  }

  @override
  Future<SystemCalendarAccess> checkWriteAccess() async => writeAccess;

  @override
  Future<SystemCalendarAccess> requestWriteAccess() async {
    requestWriteCalls++;
    return writeAccess;
  }

  @override
  Future<List<ExternalCalendarInfo>> listCalendars() async => [...calendars];

  @override
  Future<List<ExternalCalendarEvent>> listEvents(
    DateTime start,
    DateTime end,
  ) async {
    if (access != SystemCalendarAccess.granted) return const [];
    return [
      for (final event in events.values)
        if (event.end.isAfter(start) && event.start.isBefore(end)) event,
    ];
  }

  @override
  Future<ExternalCalendarInfo?> ensureDedicatedCalendar({
    required String name,
    required int colorValue,
    String? existingId,
  }) async {
    if (writeAccess != SystemCalendarAccess.granted) return null;
    for (final calendar in calendars) {
      if (calendar.id == existingId && calendar.isLocal) return calendar;
    }
    for (final calendar in calendars) {
      if (calendar.isLocal && calendar.name == name) return calendar;
    }
    return addCalendar(name: name, colorValue: colorValue, isLocal: true);
  }

  @override
  Future<bool> deleteDedicatedCalendar(String calendarId) async {
    if (writeAccess != SystemCalendarAccess.granted) return false;
    final index = calendars.indexWhere(
      (calendar) => calendar.id == calendarId && calendar.isLocal,
    );
    if (index < 0) return false;
    calendars.removeAt(index);
    events.removeWhere((_, event) => event.calendarId == calendarId);
    return true;
  }

  @override
  Future<ExternalCalendarEvent?> createEvent(
    String calendarId,
    SystemCalendarEventDraft draft,
  ) async {
    createCalls++;
    targetedWriteCalendarIds.add(calendarId);
    if (failCreate ||
        failCreateTitles.contains(draft.title) ||
        writeAccess != SystemCalendarAccess.granted) {
      return null;
    }
    final target = calendars.where((calendar) => calendar.id == calendarId);
    if (target.isEmpty || !target.first.isLocal) return null;
    return addEvent(
      calendarId: calendarId,
      title: draft.title,
      start: draft.start,
      end: draft.end,
      allDay: draft.allDay,
      location: draft.location,
      notes: draft.notes,
    );
  }

  @override
  Future<ExternalCalendarEvent?> updateEvent(
    String eventId,
    String calendarId,
    SystemCalendarEventDraft draft,
  ) async {
    updateCalls++;
    targetedWriteCalendarIds.add(calendarId);
    if (failUpdate || writeAccess != SystemCalendarAccess.granted) return null;
    final current = events[eventId];
    if (current == null || current.calendarId != calendarId) return null;
    final target = calendars.where((calendar) => calendar.id == calendarId);
    if (target.isEmpty || !target.first.isLocal) return null;
    return updateEventExternally(
      eventId,
      title: draft.title,
      start: draft.start,
      end: draft.end,
      allDay: draft.allDay,
      location: draft.location,
      notes: draft.notes,
    );
  }

  @override
  Future<bool> deleteEvent(String eventId) async {
    deleteCalls++;
    targetedDeleteEventIds.add(eventId);
    if (failDelete || writeAccess != SystemCalendarAccess.granted) return false;
    events.remove(eventId);
    return true;
  }

  @override
  Future<List<ExternalCalendarEvent>> getEventsByIds(
    Iterable<String> eventIds,
  ) async {
    final ids = eventIds.toList();
    getEventsByIdsBatchSizes.add(ids.length);
    return [
      for (final id in ids)
        if (events[id] != null) events[id]!,
    ];
  }

  @override
  Future<bool> openInSystemCalendar({
    required String eventId,
    required DateTime start,
  }) async {
    openedEventIds.add(eventId);
    return true;
  }
}
