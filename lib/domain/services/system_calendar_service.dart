import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/utils/platform_target.dart';

enum SystemCalendarAccess { granted, denied, notDetermined, unsupported }

class ExternalCalendarInfo {
  const ExternalCalendarInfo({
    required this.id,
    required this.name,
    required this.colorValue,
    this.accountName,
    this.isLocal = false,
  });

  final String id;
  final String name;
  final int colorValue;
  final String? accountName;

  /// True for a local (on-device) calendar; the dedicated DaySpark calendar is
  /// always local.
  final bool isLocal;

  factory ExternalCalendarInfo.fromMap(Map<Object?, Object?> map) =>
      ExternalCalendarInfo(
        id: '${map['id']}',
        name: '${map['name'] ?? ''}',
        colorValue: ((map['color'] as num?)?.toInt() ?? 0xFF5F7183) & 0xFFFFFFFF,
        accountName: map['account'] as String?,
        isLocal: map['local'] == true || map['accountType'] == 'LOCAL',
      );
}

class ExternalCalendarEvent {
  const ExternalCalendarEvent({
    required this.id,
    required this.eventId,
    required this.calendarId,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.location,
    this.notes,
  });

  final String id;

  /// Stable event identifier used by write/update/delete calls and by the
  /// local sync mapping. [id] is the per-instance display identifier.
  final String eventId;
  final String calendarId;
  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;
  final String? notes;

  factory ExternalCalendarEvent.fromMap(Map<Object?, Object?> map) {
    final rawId = '${map['id']}';
    final rawEventId = map['eventId'];
    return ExternalCalendarEvent(
      id: rawId,
      eventId: rawEventId == null || '$rawEventId'.isEmpty
          ? rawId
          : '$rawEventId',
      calendarId: '${map['calendarId']}',
      title: '${map['title'] ?? ''}',
      start: DateTime.fromMillisecondsSinceEpoch(
        (map['startMs'] as num).toInt(),
      ),
      end: DateTime.fromMillisecondsSinceEpoch(
        (map['endMs'] as num).toInt(),
      ),
      allDay: map['allDay'] == true,
      location: _cleanText(map['location']),
      notes: _cleanText(map['notes']),
    );
  }

  static String? _cleanText(Object? value) {
    if (value is! String) return null;
    return value.trim().isEmpty ? null : value;
  }
}

class SystemCalendarEventDraft {
  const SystemCalendarEventDraft({
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    this.location,
    this.notes,
  });

  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;
  final String? notes;
}

/// Bridge to Android CalendarContract / iOS EventKit.
///
/// Reads are allowed for every readable system calendar (never stored in the
/// database or outbox). Writes are only issued by the sync engine and must
/// target the dedicated local “DaySpark” calendar.
class SystemCalendarService {
  const SystemCalendarService({MethodChannel? channel})
    : _customChannel = channel,
      _channel = channel ?? const MethodChannel('com.dayspark.app/system_calendar');

  final MethodChannel? _customChannel;
  final MethodChannel _channel;

  /// True when this instance targets the real OS CalendarContract / EventKit
  /// channel rather than an injected mock channel or test fake subclass.
  bool get isDefaultPlatformChannel =>
      _customChannel == null && runtimeType == SystemCalendarService;

  /// Only the Android/iOS hosts register this channel. Desktop, web and VM
  /// tests have no handler, so answer `unsupported` without a round trip
  /// that could hang a pending caller.
  static bool get _supported => isNativeMobile;

  static const Duration _timeout = Duration(seconds: 5);
  // The system permission dialog waits for a user decision. A short RPC
  // timeout abandons the pending result and leaves the page stale until
  // it is reopened.
  static const Duration _permissionTimeout = Duration(minutes: 2);

  static SystemCalendarAccess _parseAccess(String? raw) => switch (raw) {
    'granted' => SystemCalendarAccess.granted,
    'notDetermined' => SystemCalendarAccess.notDetermined,
    'unsupported' => SystemCalendarAccess.unsupported,
    _ => SystemCalendarAccess.denied,
  };

  Future<SystemCalendarAccess> checkAccess() => _accessCall('status');

  Future<SystemCalendarAccess> requestAccess() =>
      _accessCall('requestAccess', timeout: _permissionTimeout);

  Future<SystemCalendarAccess> checkWriteAccess() => _accessCall('writeStatus');

  Future<SystemCalendarAccess> requestWriteAccess() =>
      _accessCall('requestWriteAccess', timeout: _permissionTimeout);

  Future<SystemCalendarAccess> _accessCall(
    String method, {
    Duration timeout = _timeout,
  }) async {
    if (!_supported) return SystemCalendarAccess.unsupported;
    try {
      final raw = await _channel.invokeMethod<String>(method).timeout(timeout);
      return _parseAccess(raw);
    } on MissingPluginException {
      return SystemCalendarAccess.unsupported;
    } on PlatformException {
      return method == 'requestAccess' || method == 'requestWriteAccess'
          ? SystemCalendarAccess.denied
          : SystemCalendarAccess.unsupported;
    } on TimeoutException {
      return method == 'requestAccess' || method == 'requestWriteAccess'
          ? SystemCalendarAccess.denied
          : SystemCalendarAccess.unsupported;
    }
  }

  Future<List<ExternalCalendarInfo>> listCalendars() async {
    if (!_supported) return const [];
    try {
      final raw = await _channel
          .invokeMethod<List<Object?>>('listCalendars')
          .timeout(_timeout);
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
    } on TimeoutException {
      return const [];
    }
  }

  Future<List<ExternalCalendarEvent>> listEvents(
    DateTime start,
    DateTime end,
  ) async {
    if (!_supported) return const [];
    try {
      final raw = await _channel
          .invokeMethod<List<Object?>>('listEvents', {
            'startMs': start.millisecondsSinceEpoch,
            'endMs': end.millisecondsSinceEpoch,
          })
          .timeout(_timeout);
      return _parseEvents(raw);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('system calendar listEvents: $error');
      return const [];
    } on TimeoutException {
      return const [];
    }
  }

  /// Finds (by [existingId] when still present) or creates the dedicated
  /// local DaySpark calendar. Returns null when unavailable or not permitted.
  Future<ExternalCalendarInfo?> ensureDedicatedCalendar({
    required String name,
    required int colorValue,
    String? existingId,
  }) async {
    if (!_supported) return null;
    try {
      final raw = await _channel
          .invokeMethod<Object?>('ensureDedicatedCalendar', {
            'name': name,
            'color': colorValue,
            'existingId': existingId,
          })
          .timeout(_timeout);
      if (raw is Map) {
        return ExternalCalendarInfo.fromMap(raw as Map<Object?, Object?>);
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('system calendar ensureDedicatedCalendar: $error');
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<bool> deleteDedicatedCalendar(String calendarId) async {
    if (!_supported) return false;
    try {
      final raw = await _channel
          .invokeMethod<bool>('deleteDedicatedCalendar', {
            'calendarId': calendarId,
          })
          .timeout(_timeout);
      return raw == true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('system calendar deleteDedicatedCalendar: $error');
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<ExternalCalendarEvent?> createEvent(
    String calendarId,
    SystemCalendarEventDraft draft,
  ) => _writeEvent('createEvent', {
    'calendarId': calendarId,
    ..._draftArgs(draft),
  });

  Future<ExternalCalendarEvent?> updateEvent(
    String eventId,
    String calendarId,
    SystemCalendarEventDraft draft,
  ) => _writeEvent('updateEvent', {
    'eventId': eventId,
    'calendarId': calendarId,
    ..._draftArgs(draft),
  });

  Future<bool> deleteEvent(String eventId) async {
    if (!_supported) return false;
    try {
      final raw = await _channel
          .invokeMethod<bool>('deleteEvent', {'eventId': eventId})
          .timeout(_timeout);
      return raw == true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('system calendar deleteEvent: $error');
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<List<ExternalCalendarEvent>> getEventsByIds(
    Iterable<String> eventIds,
  ) async {
    final ids = eventIds.where((id) => id.isNotEmpty).toList();
    if (!_supported || ids.isEmpty) return const [];
    try {
      final raw = await _channel
          .invokeMethod<List<Object?>>('getEventsByIds', {'eventIds': ids})
          .timeout(_timeout);
      return _parseEvents(raw);
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (error) {
      debugPrint('system calendar getEventsByIds: $error');
      return const [];
    } on TimeoutException {
      return const [];
    }
  }

  Future<bool> openInSystemCalendar({
    required String eventId,
    required DateTime start,
  }) async {
    if (!_supported) return false;
    try {
      final raw = await _channel
          .invokeMethod<bool>('openInSystemCalendar', {
            'eventId': eventId,
            'startMs': start.millisecondsSinceEpoch,
          })
          .timeout(_timeout);
      return raw == true;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      debugPrint('system calendar openInSystemCalendar: $error');
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Map<String, Object?> _draftArgs(SystemCalendarEventDraft draft) => {
    'title': draft.title,
    'startMs': draft.start.millisecondsSinceEpoch,
    'endMs': draft.end.millisecondsSinceEpoch,
    'allDay': draft.allDay,
    'location': draft.location,
    'notes': draft.notes,
  };

  List<ExternalCalendarEvent> _parseEvents(List<Object?>? raw) {
    if (raw == null) return const [];
    return [
      for (final item in raw)
        if (item is Map)
          ExternalCalendarEvent.fromMap(item as Map<Object?, Object?>),
    ];
  }

  Future<ExternalCalendarEvent?> _writeEvent(
    String method,
    Map<String, Object?> args,
  ) async {
    if (!_supported) return null;
    try {
      final raw = await _channel
          .invokeMethod<Object?>(method, args)
          .timeout(_timeout);
      if (raw is Map) {
        return ExternalCalendarEvent.fromMap(raw as Map<Object?, Object?>);
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      debugPrint('system calendar $method: $error');
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
