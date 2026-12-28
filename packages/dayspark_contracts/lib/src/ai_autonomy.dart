/// Whether a task can be completed by an AI agent on its own, or needs the
/// human to take part. Agents write this judgement when they create or update
/// a task through MCP; the app shows it and lets the human edit it.
///
/// Canonical wire values are [aiAutonomyAutonomous] and
/// [aiAutonomyHumanRequired]; `null` means "not judged" (any task written
/// before this field existed, or written without a judgement).
library;

/// An agent can finish this task completely without the human: writing code,
/// docs, local tests, file edits inside the project.
const String aiAutonomyAutonomous = 'autonomous';

/// The human must take part: physical device / real-browser / real-account
/// acceptance, product decisions, credentials, camera experiments, personal
/// reading, thesis review — anything an agent cannot finish alone.
const String aiAutonomyHumanRequired = 'human_required';

const Set<String> aiAutonomyValues = {
  aiAutonomyAutonomous,
  aiAutonomyHumanRequired,
};

/// Upper bound for [normalizeAiAutonomyReasonWire]; longer text is rejected at
/// write boundaries instead of being silently cut.
const int aiAutonomyReasonMaxLength = 500;

/// Strict wire normalization shared by the server, the client sync payload
/// and the MCP task tools. `null` or a blank string means "not judged".
/// Anything else that is not a known token throws [FormatException].
String? normalizeAiAutonomyWire(Object? raw) {
  if (raw == null) return null;
  if (raw is! String) {
    throw const FormatException('invalid aiAutonomy');
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (!aiAutonomyValues.contains(trimmed)) {
    throw const FormatException('invalid aiAutonomy');
  }
  return trimmed;
}

/// Lenient read for local rows / older remote payloads: an unknown or
/// malformed value reads as "not judged" instead of failing a sync pull.
String? normalizeAiAutonomyRead(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return aiAutonomyValues.contains(trimmed) ? trimmed : null;
}

/// Strict wire normalization for the one-line reason beside the judgement.
/// `null` or a blank string means no reason; a non-string or overlong value
/// throws [FormatException].
String? normalizeAiAutonomyReasonWire(Object? raw) {
  if (raw == null) return null;
  if (raw is! String) {
    throw const FormatException('invalid aiAutonomyReason');
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > aiAutonomyReasonMaxLength) {
    throw const FormatException('invalid aiAutonomyReason');
  }
  return trimmed;
}

/// Lenient read for rows and remote payloads: blank, overlong or non-string
/// values read as no reason.
String? normalizeAiAutonomyReasonRead(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > aiAutonomyReasonMaxLength) {
    return null;
  }
  return trimmed;
}
