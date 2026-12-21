import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum SystemCalendarAccess { granted, denied, notDetermined, unsupported }

class ExternalCalendarInfo {
  const ExternalCalendarInfo({
    required this.id,
    required this.name,
    required this.colorValue,
    this.accountName,
  });

  final String id;
  final String name;
  final int colorValue;
  final String? accountName;

  factory ExternalCalendarInfo.fromMap(Map<Object?, Object?> map) =>
      ExternalCalendarInfo(
        id: '${map['id']}',
        name: '${map['name'] ?? ''}',
        colorValue: ((map['color'] as num?)?.toInt() ?? 0xFF5F7183) & 0xFFFFFFFF,
        accountName: map['account'] as String?,
      );
}

class ExternalCalendarEvent {
  const ExternalCalendarEvent({
    required this.id,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.location,
  });

  final String id;
  final String calendarId;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;

  factory ExternalCalendarEvent.fromMap(Map<Object?, Object?> map) =>
      ExternalCalendarEvent(
        id: '${map['id']}',
        calendarId: '${map['calendarId']}',
        title: '${map['title'] ?? ''}',
        start: DateTime.fromMillisecondsSinceEpoch(
          (map['startMs'] as num).toInt(),
        ),
        end: DateTime.fromMillisecondsSinceEpoch(
          (map['endMs'] as num).toInt(),
        ),
        allDay: map['allDay'] == true,
        location: (map['location'] as String?)?.trim().isEmpty == true
            ? null
            : map['location'] as String?,
      );
}

/// Read-only bridge to Android CalendarContract / iOS EventKit. Never writes
/// to the system calendar and never stores events in sync/outbox tables.
class SystemCalendarService {
  const SystemCalendarService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.dayspark.app/system_calendar');

  final MethodChannel _channel;

  static SystemCalendarAccess _parseAccess(String? raw) => switch (raw) {
    'granted' => SystemCalendarAccess.granted,
    'notDetermined' => SystemCalendarAccess.notDetermined,
    'unsupported' => SystemCalendarAccess.unsupported,
    _ => SystemCalendarAccess.denied,
  };

  Future<SystemCalendarAccess> checkAccess() async {
    try {
      final raw = await _channel.invokeMethod<String>('status');
      return _parseAccess(raw);
    } on MissingPluginException {
      return SystemCalendarAccess.unsupported;
    } on PlatformException {
      return SystemCalendarAccess.unsupported;
    }
  }

  Future<SystemCalendarAccess> requestAccess() async {
    try {
      final raw = await _channel.invokeMethod<String>('requestAccess');
      return _parseAccess(raw);
    } on MissingPluginException {
      return SystemCalendarAccess.unsupported;
    } on PlatformException {
      return SystemCalendarAccess.denied;
    }
  }

  Future<List<ExternalCalendarInfo>> listCalendars() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('listCalendars');
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            ExternalCalendarInfo.fromMap(item as Map<Object?, Object?>),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('system calendar listCalendars: $error');
      return const [];
    }
  }

  Future<List<ExternalCalendarEvent>> listEvents(
    DateTime start,
    DateTime end,
  ) async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('listEvents', {
        'startMs': start.millisecondsSinceEpoch,
        'endMs': end.millisecondsSinceEpoch,
      });
      if (raw == null) return const [];
      return [
        for (final item in raw)
          if (item is Map)
            ExternalCalendarEvent.fromMap(item as Map<Object?, Object?>),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('system calendar listEvents: $error');
      return const [];
    }
  }
}
