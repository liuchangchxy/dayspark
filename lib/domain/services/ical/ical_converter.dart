import 'package:drift/drift.dart';
import 'package:enough_icalendar/enough_icalendar.dart';
import 'package:flutter/foundation.dart';

import '../../../data/local/database/app_database.dart';
import '../../utils/due_semantics.dart';
import '../../utils/recurring_event_helper.dart';

class IcalConverter {
  String eventToIcal(Event event) {
    final cal = VCalendar();
    cal.productId = '-//CalendarTodoApp//EN';

    final vevent = VEvent();
    // Events have no uid column since schema v8; synthesize a stable UID for export.
    vevent.uid = 'dayspark-event-${event.id}@dayspark';
    vevent.summary = event.summary;
    if (event.isAllDay) {
      vevent.setProperty(
        DateTimeProperty('DTSTART;VALUE=DATE:${_icsDate(event.startDt)}'),
      );
      vevent.setProperty(
        DateTimeProperty('DTEND;VALUE=DATE:${_icsDate(event.endDt)}'),
      );
    } else {
      vevent.start = event.startDt;
      vevent.end = event.endDt;
    }
    vevent.timeStamp = DateTime.now();

    if (event.description != null) {
      vevent.description = event.description;
    }
    if (event.location != null) {
      vevent.location = event.location;
    }
    if (event.rrule != null && event.rrule!.isNotEmpty) {
      final recurrence = Recurrence.parse(event.rrule!);
      vevent.recurrenceRule = recurrence;
    }
    // A series that dropped single occurrences must say so on export, or the
    // receiving calendar would resurrect them.
    final excluded = parseExdates(event.exdates);
    if (excluded.isNotEmpty) {
      vevent.excludingRecurrenceDates = excluded
          .map((value) => DateTimeOrDuration(value, null))
          .toList();
    }

    cal.children.add(vevent);
    return cal.toString();
  }

  String todoToIcal(Todo todo) {
    final cal = VCalendar();
    cal.productId = '-//CalendarTodoApp//EN';

    final vtodo = VTodo();
    // Todos have no uid column since schema v8; synthesize a stable UID for export.
    vtodo.uid = 'dayspark-todo-${todo.id}@dayspark';
    vtodo.summary = todo.summary;
    vtodo.timeStamp = DateTime.now();

    if (todo.dueDate != null) {
      if (dueHasClock(todo.dueDate, explicit: todo.dueHasTime)) {
        vtodo.setProperty(
          TextProperty('DUE:${_icsDateTimeUtc(todo.dueDate!)}'),
        );
      } else {
        vtodo.setProperty(
          DateTimeProperty('DUE;VALUE=DATE:${_icsDate(todo.dueDate!)}'),
        );
      }
    }
    if (todo.startDate != null) {
      vtodo.start = todo.startDate;
    }
    if (todo.description != null) {
      vtodo.description = todo.description;
    }
    if (todo.priority > 0) {
      vtodo.priorityInt = todo.priority;
    }
    if (todo.percentComplete > 0) {
      vtodo.percentComplete = todo.percentComplete;
    }
    if (todo.completedAt != null) {
      vtodo.completed = todo.completedAt;
    }

    vtodo.status = mapTodoStatus(todo.status);

    if (todo.rrule != null && todo.rrule!.isNotEmpty) {
      final recurrence = Recurrence.parse(todo.rrule!);
      vtodo.recurrenceRule = recurrence;
    }

    cal.children.add(vtodo);
    return cal.toString();
  }

  EventsCompanion icalToEventCompanion(String icalData, int calendarId) {
    final component = VComponent.parse(icalData);
    if (component is! VCalendar) {
      throw FormatException('Expected VCALENDAR, got ${component.name}');
    }

    final vevent = component.event;
    if (vevent == null) {
      throw FormatException('No VEVENT found in iCalendar data');
    }

    final start = vevent.start;
    if (start == null) {
      throw FormatException('VEVENT missing DTSTART');
    }
    final end = vevent.end ?? start.add(const Duration(hours: 1));
    final isAllDay = _isAllDay(vevent);

    return EventsCompanion.insert(
      calendarId: calendarId,
      summary: vevent.summary ?? '',
      startDt: start,
      endDt: end,
      isAllDay: Value(isAllDay),
      description: Value(vevent.description),
      location: Value(vevent.location),
      rrule: Value(vevent.recurrenceRule?.toString()),
      exdates: Value(_exdatesFromIcal(vevent)),
      icsUid: Value(vevent.uid),
    );
  }

  /// Imported EXDATEs land in the same newline-delimited form the app writes.
  ///
  /// The package hands back [DateTimeOrDuration] wrappers, never bare
  /// [DateTime]s — the same shape this converter writes on export. Filtering
  /// for DateTime drops every value and silently imports the series with no
  /// exclusions, so the deleted occurrences come back.
  static String? _exdatesFromIcal(VEvent vevent) {
    final values = vevent.excludingRecurrenceDates
        ?.map((value) => value.dateTime)
        .whereType<DateTime>()
        .toList();
    if (values == null || values.isEmpty) return null;
    return encodeExdates(values);
  }

  TodosCompanion icalToTodoCompanion(String icalData, int calendarId) {
    final component = VComponent.parse(icalData);
    if (component is! VCalendar) {
      throw FormatException('Expected VCALENDAR, got ${component.name}');
    }

    final vtodo = component.todo;
    if (vtodo == null) {
      throw FormatException('No VTODO found in iCalendar data');
    }

    final dueProp = vtodo.getProperty<Property>('DUE');
    final due = vtodo.due;
    final bool? dueHasTime;
    if (due == null) {
      dueHasTime = null;
    } else {
      final dueValueType = dueProp?.parameters['VALUE']?.textValue
          .toUpperCase();
      if (dueValueType == 'DATE') {
        dueHasTime = false;
      } else if (dueValueType == 'DATE-TIME') {
        dueHasTime = true;
      } else {
        final raw = dueProp?.textValue ?? '';
        if (RegExp(r'^\d{8}$').hasMatch(raw)) {
          dueHasTime = false;
        } else if (raw.contains('T')) {
          dueHasTime = true;
        } else {
          dueHasTime = due.hour != 0 || due.minute != 0 || due.second != 0;
        }
      }
    }

    return TodosCompanion.insert(
      calendarId: calendarId,
      summary: vtodo.summary ?? '',
      priority: Value(vtodo.priorityInt ?? 0),
      status: Value(_todoStatusToString(vtodo.status)),
      dueDate: Value(due),
      dueHasTime: Value(dueHasTime),
      description: Value(vtodo.description),
      rrule: Value(vtodo.recurrenceRule?.toString()),
      startDate: Value(vtodo.start),
      completedAt: Value(vtodo.completed),
      percentComplete: Value(vtodo.percentComplete ?? 0),
      icsUid: Value(vtodo.uid),
    );
  }

  String? detectComponentType(String icalData) {
    try {
      final component = VComponent.parse(icalData);
      if (component is! VCalendar) return null;

      if (component.event != null) return 'VEVENT';
      if (component.todo != null) return 'VTODO';
      return null;
    } catch (e) {
      debugPrint('ical: detectType error: $e');
      return null;
    }
  }

  bool _isAllDay(VEvent event) {
    final dtStart = event.getProperty<Property>('DTSTART');
    final startValueType = dtStart?.parameters['VALUE']?.textValue
        .toUpperCase();
    if (startValueType == 'DATE') return true;
    if (startValueType == 'DATE-TIME') return false;
    final rawStart = dtStart?.textValue ?? '';
    if (RegExp(r'^\d{8}$').hasMatch(rawStart)) return true;
    if (rawStart.contains('T')) return false;
    final start = event.start;
    if (start == null) return false;
    final end = event.end;
    if (end != null) {
      return start.hour == 0 &&
          start.minute == 0 &&
          start.second == 0 &&
          end.hour == 0 &&
          end.minute == 0 &&
          end.second == 0;
    }
    return false;
  }

  static String _icsDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}'
      '${value.month.toString().padLeft(2, '0')}'
      '${value.day.toString().padLeft(2, '0')}';

  static String _icsDateTimeUtc(DateTime value) {
    final utc = value.toUtc();
    return '${_icsDate(utc)}T'
        '${utc.hour.toString().padLeft(2, '0')}'
        '${utc.minute.toString().padLeft(2, '0')}'
        '${utc.second.toString().padLeft(2, '0')}Z';
  }

  TodoStatus mapTodoStatus(String status) {
    switch (status.toUpperCase()) {
      case 'COMPLETED':
        return TodoStatus.completed;
      case 'IN-PROCESS':
      case 'INPROCESS':
        return TodoStatus.inProcess;
      case 'CANCELLED':
        return TodoStatus.cancelled;
      case 'NEEDS-ACTION':
      default:
        return TodoStatus.needsAction;
    }
  }

  String _todoStatusToString(TodoStatus status) {
    switch (status) {
      case TodoStatus.completed:
        return 'COMPLETED';
      case TodoStatus.inProcess:
        return 'IN-PROCESS';
      case TodoStatus.cancelled:
        return 'CANCELLED';
      case TodoStatus.needsAction:
      case TodoStatus.unknown:
        return 'NEEDS-ACTION';
    }
  }
}
