/// R9.1 §13.8: estimated effort is stored in minutes. Canonical values are
/// null (not estimated) or a positive integer; 0 and negative values mean
/// "not estimated" at read boundaries, and the default slot is one hour.
library;

const int defaultEffortMinutes = 60;

/// Normalises a raw estimate: anything that is not a positive integer minute
/// count becomes null ("not estimated").
int? normalizeEffortMinutes(int? value) =>
    value == null || value <= 0 ? null : value;

/// The slot duration used when planning a to-do: its estimate, or 60 minutes
/// when the estimate is missing or invalid.
Duration effortSlotDuration(int? effortMinutes) =>
    Duration(minutes: normalizeEffortMinutes(effortMinutes) ?? defaultEffortMinutes);
