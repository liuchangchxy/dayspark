import 'dart:convert';

import 'package:dayspark/domain/utils/effort.dart';

/// One subtask stored inside a to-do template (R12 #3).
///
/// Only the fields a template owns are kept: title, priority and estimated
/// effort. Reminders, recurrence and tags never belong to a template subtask.
class TodoTemplateSubtask {
  const TodoTemplateSubtask({
    required this.title,
    this.priority = 0,
    this.effortMinutes,
  });

  final String title;
  final int priority;
  final int? effortMinutes;

  factory TodoTemplateSubtask.fromJson(Map<String, dynamic> json) {
    final rawTitle = json['title'];
    final rawPriority = json['priority'];
    final rawEffort = json['effortMinutes'];
    final title = rawTitle is String ? rawTitle.trim() : '';
    final priority = rawPriority is int ? rawPriority : 0;
    return TodoTemplateSubtask(
      title: title,
      priority: priority < 0 ? 0 : (priority > 3 ? 3 : priority),
      effortMinutes: rawEffort is int ? normalizeEffortMinutes(rawEffort) : null,
    );
  }

  Map<String, Object?> toJson() => {
    'title': title,
    'priority': priority,
    'effortMinutes': normalizeEffortMinutes(effortMinutes),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TodoTemplateSubtask &&
          other.title == title &&
          other.priority == priority &&
          other.effortMinutes == effortMinutes;

  @override
  int get hashCode => Object.hash(title, priority, effortMinutes);

  @override
  String toString() =>
      'TodoTemplateSubtask(title: $title, priority: $priority, '
      'effortMinutes: $effortMinutes)';
}

List<String> _cleanTagNames(Iterable<String> names) {
  final seen = <String>{};
  final clean = <String>[];
  for (final raw in names) {
    final name = raw.trim();
    if (name.isEmpty || !seen.add(name)) continue;
    clean.add(name);
  }
  clean.sort();
  return clean;
}

/// Encodes template tag names as a stable JSON string array.
String encodeTemplateTags(Iterable<String> names) =>
    jsonEncode(_cleanTagNames(names));

/// Decodes the stored tag names. Corrupt or non-array JSON yields an empty
/// list instead of throwing.
List<String> decodeTemplateTags(String? json) {
  if (json == null || json.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(json);
    if (decoded is! List) return const [];
    return List.unmodifiable(
      _cleanTagNames(decoded.whereType<String>()),
    );
  } catch (_) {
    return const [];
  }
}

/// Encodes template subtasks, dropping rows without a title.
String encodeTemplateSubtasks(Iterable<TodoTemplateSubtask> subtasks) {
  final rows = <Map<String, Object?>>[];
  for (final subtask in subtasks) {
    final title = subtask.title.trim();
    if (title.isEmpty) continue;
    rows.add(
      TodoTemplateSubtask(
        title: title,
        priority: subtask.priority < 0
            ? 0
            : (subtask.priority > 3 ? 3 : subtask.priority),
        effortMinutes: normalizeEffortMinutes(subtask.effortMinutes),
      ).toJson(),
    );
  }
  return jsonEncode(rows);
}

/// Decodes the stored subtasks. Corrupt JSON or malformed entries are skipped;
/// this never throws.
List<TodoTemplateSubtask> decodeTemplateSubtasks(String? json) {
  if (json == null || json.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(json);
    if (decoded is! List) return const [];
    final out = <TodoTemplateSubtask>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final subtask = TodoTemplateSubtask.fromJson(
        Map<String, dynamic>.from(item),
      );
      if (subtask.title.isNotEmpty) out.add(subtask);
    }
    return List.unmodifiable(out);
  } catch (_) {
    return const [];
  }
}
