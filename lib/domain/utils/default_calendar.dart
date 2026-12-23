import 'package:dayspark/data/local/database/app_database.dart' show Calendar;

/// R9.1 §23: the Default Calendar is one persisted, synced attribute.
///
/// Every "which calendar did the user last see" question resolves here, so no
/// caller has to fall back to `calendars.first` — the exact bug the spec calls
/// out by name (§24.2, appendix C). Ordering is only the tie-break for a
/// database that predates the column or has never had a default written.
/// Picks the calendar marked as default, falling back to the first one when
/// no default has been written yet. Returns null for an empty collection.
Calendar? resolveDefaultCalendar(Iterable<Calendar> calendars) {
  Calendar? first;
  for (final calendar in calendars) {
    if (calendar.isDefault) return calendar;
    first ??= calendar;
  }
  return first;
}

Calendar? defaultCalendarOf(List<Calendar> calendars) =>
    resolveDefaultCalendar(calendars);

/// The default calendar's id, or null when there is no calendar at all.
int? defaultCalendarIdOf(List<Calendar> calendars) =>
    defaultCalendarOf(calendars)?.id;
