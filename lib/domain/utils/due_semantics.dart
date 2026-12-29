/// R9.1 §5.5 / §23: a deadline either names a calendar day or a moment in one.
///
/// The stored `dueDate` alone cannot say which: a date-only deadline and one
/// set to exactly midnight are both `00:00` on the same day. The row therefore
/// carries `dueHasTime`, and these two helpers are the only place that decides
/// what a deadline means — so the display sites cannot drift apart again.
library;

/// Whether [due] carries a clock time.
///
/// [explicit] is the row's `dueHasTime`. Legacy rows (null) treat both
/// midnight in [due]'s own zone (covering local midnight and UTC civil-day
/// `00:00Z`) and local midnight of a UTC instant (covering pre-column rows
/// written as local midnight before serialising to UTC, e.g. `16:00Z` in
/// UTC+8) as date-only.
bool dueHasClock(DateTime? due, {bool? explicit}) {
  if (due == null) return false;
  if (explicit != null) return explicit;
  if (due.hour == 0 && due.minute == 0) return false;
  if (due.isUtc) {
    final local = due.toLocal();
    if (local.hour == 0 && local.minute == 0) return false;
  }
  return true;
}

/// Restores a wire/backup todo deadline according to [dueHasClock].
///
/// - Explicit `false`: UTC civil day.
/// - Explicit `true`: exact instant preserved.
/// - Legacy `null`: both UTC midnight (`00:00Z`) and local midnight (e.g.
///   `16:00Z` in UTC+8) restore as date-only on the matching calendar day;
///   all other instants keep their exact clock time.
DateTime? resolveDueFromWire(DateTime? rawDue, {required bool? explicit}) {
  if (rawDue == null) return null;
  if (explicit == false) return civilDateFromInstant(rawDue);
  if (dueHasClock(rawDue, explicit: explicit)) return rawDue;
  final utc = rawDue.toUtc();
  if (utc.hour == 0 && utc.minute == 0) {
    return civilDateFromInstant(utc);
  }
  final local = utc.toLocal();
  return DateTime(local.year, local.month, local.day);
}

/// The value to store in `dueHasTime` for a deadline the user just wrote.
///
/// A cleared deadline has no kind at all, so the column goes back to null.
bool? dueKindFor(DateTime? due, {required bool withTime}) {
  if (due == null) return null;
  return withTime;
}

/// Normalises a deadline for storage: a date-only deadline keeps no clock.
DateTime? dueValueFor(DateTime? due, {required bool withTime}) {
  if (due == null) return null;
  if (withTime) return due;
  return DateTime(due.year, due.month, due.day);
}

/// Encodes a date-only civil day as UTC midnight (`YYYY-MM-DDT00:00:00.000Z`)
/// so the calendar date stays identical across time zones (e.g. Asia/Shanghai
/// and America/Los_Angeles). Timed values must keep using instant ISO-8601.
String? civilDateIsoOf(DateTime? dt) {
  if (dt == null) return null;
  return DateTime.utc(dt.year, dt.month, dt.day).toIso8601String();
}

/// Restores a date-only wire instant to local midnight of its UTC civil day.
/// Timed values keep their exact instant semantics and must not call this.
DateTime? civilDateFromInstant(DateTime? instant) {
  if (instant == null) return null;
  final utc = instant.toUtc();
  return DateTime(utc.year, utc.month, utc.day);
}
