/// Count, earliest instant and latest instant of the reminders still to ring.
///
/// [lastAt] is the scheduling horizon: the furthest future fire time the plan
/// currently reaches (R9.1 §43). It equals [nextAt] when only one reminder is
/// scheduled.
final class ReminderSummary {
  const ReminderSummary({
    required this.count,
    required this.nextAt,
    DateTime? lastAt,
  }) : lastAt = lastAt ?? nextAt;

  final int count;
  final DateTime nextAt;
  final DateTime lastAt;
}

/// Collapses planned and snoozed fire times into one "next ring" summary.
/// Instants at or before [now] have already fired and do not count.
ReminderSummary? summarizeReminders(
  Iterable<DateTime> fireAts, {
  required DateTime now,
}) {
  var count = 0;
  DateTime? next;
  DateTime? last;
  for (final at in fireAts) {
    if (!at.isAfter(now)) continue;
    count++;
    if (next == null || at.isBefore(next)) next = at;
    if (last == null || at.isAfter(last)) last = at;
  }
  if (next == null) return null;
  return ReminderSummary(count: count, nextAt: next, lastAt: last);
}
