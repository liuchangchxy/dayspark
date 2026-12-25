import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'package:drift/drift.dart' hide isNull, isNotNull;

import '../db.dart';
import 'schemas.dart';

/// Registry of valid spaces: two built-ins plus synced human-created project
/// space records.
class SpaceRegistry {
  const SpaceRegistry(this.spaces);

  final List<Map<String, Object?>> spaces;

  Iterable<String> get slugs =>
      spaces.map((space) => space['slug']! as String);

  bool contains(String slug) => slugs.contains(slug);

  Map<String, Object?>? find(String slug) {
    for (final space in spaces) {
      if (space['slug'] == slug) return space;
    }
    return null;
  }

  String nameOf(String slug) =>
      find(slug)?['name'] as String? ?? spaceDisplayName(slug);

  Map<String, Object?> describe(String slug) =>
      find(slug) ??
      <String, Object?>{
        'slug': slug,
        'name': spaceDisplayName(slug),
        'description': null,
        'kind': spaceKindProject,
        'built_in': false,
      };
}

Future<SpaceRegistry> loadSpaceRegistry(
  AppDatabase db,
  String userId,
) async {
  final spaces = <Map<String, Object?>>[
    <String, Object?>{
      'slug': personalSpaceSlug,
      'name': personalSpaceName,
      'description': 'Personal and daily tasks',
      'kind': spaceKindPersonal,
      'built_in': true,
    },
    <String, Object?>{
      'slug': sharedSpaceSlug,
      'name': sharedSpaceName,
      'description': sharedSpaceDescription,
      'kind': spaceKindShared,
      'built_in': true,
    },
  ];
  final rows = await (db.select(db.records)..where(
        (r) => r.userId.equals(userId) & r.type.equals(RecordType.space.wireName),
      )).get();
  final seen = <String>{personalSpaceSlug, sharedSpaceSlug};
  for (final row in rows) {
    if (row.deleted) continue;
    final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
    if (payload['deletedAt'] != null) continue;
    final rawSlug = payload['slug'];
    if (rawSlug is! String) continue;
    final slug = normalizeSpaceSlug(rawSlug);
    if (slug == null || isBuiltInSpaceSlug(slug) || !seen.add(slug)) continue;
    spaces.add(<String, Object?>{
      'slug': slug,
      'name': payload['name'] is String && (payload['name'] as String).trim().isNotEmpty
          ? (payload['name'] as String).trim()
          : slug,
      'description': payload['description'],
      'kind': spaceKindProject,
      'built_in': false,
      'color': payload['color'],
      'rev': row.rev,
    });
  }
  return SpaceRegistry(spaces);
}

McpToolException _spaceNotFound(String slug, SpaceRegistry registry) {
  final valid = registry.slugs.toList()..sort();
  return McpToolException(
    mcpCodeSpaceNotFound,
    'space not found: $slug',
    'Use one of the known spaces: ${valid.join(', ')}. '
        'Project spaces are created by the user in the DaySpark app; '
        'use list_spaces to see them. Set DAYSPARK_SPACE or the '
        'x-dayspark-space header to a known space.',
    details: {'valid_spaces': valid},
  );
}

Future<SpaceRegistry> validateSessionSpace(
  AppDatabase db,
  String userId,
  String sessionSpace,
) async {
  final registry = await loadSpaceRegistry(db, userId);
  if (!registry.contains(sessionSpace)) {
    throw _spaceNotFound(sessionSpace, registry);
  }
  return registry;
}

class TaskSpaceScope {
  const TaskSpaceScope({
    required this.sessionSpace,
    required this.explicitSpace,
    required this.all,
    required this.allowed,
  });

  final String sessionSpace;

  /// Slug when the caller explicitly targeted one space; null for default scope.
  final String? explicitSpace;

  /// True only for explicit `space: "all"` read queries.
  final bool all;

  /// Allowed task space slugs when [all] is false.
  final Set<String> allowed;

  bool allows(String taskSpace) => all || allowed.contains(taskSpace);

  String get label => all
      ? 'all spaces'
      : explicitSpace != null
          ? explicitSpace!
          : '$sessionSpace + $sharedSpaceSlug';
}

String taskSpaceOfPayload(Map<String, dynamic> payload) {
  final raw = payload['spaceId'];
  if (raw is String && raw.trim().isNotEmpty) {
    return normalizeSpaceSlug(raw) ?? raw.trim().toLowerCase();
  }
  return personalSpaceSlug;
}

String taskSpaceOfRecord(RecordRow row) {
  final payload = jsonDecode(row.payloadJson) as Map<String, dynamic>;
  return taskSpaceOfPayload(payload);
}

/// Resolves the scope for task reads/writes from an optional `space` argument.
///
/// Default scope is the session space plus the shared inbox. An explicit slug
/// targets only that space; `all` is allowed for read queries only.
Future<TaskSpaceScope> resolveTaskScope(
  AppDatabase db,
  String userId,
  String sessionSpace,
  Object? rawArg, {
  bool allowAll = true,
}) async {
  final registry = await validateSessionSpace(db, userId, sessionSpace);
  return resolveTaskScopeWithRegistry(
    registry,
    sessionSpace,
    rawArg,
    allowAll: allowAll,
  );
}

TaskSpaceScope resolveTaskScopeWithRegistry(
  SpaceRegistry registry,
  String sessionSpace,
  Object? rawArg, {
  bool allowAll = true,
}) {
  if (rawArg == null) {
    return TaskSpaceScope(
      sessionSpace: sessionSpace,
      explicitSpace: null,
      all: false,
      allowed: {sessionSpace, sharedSpaceSlug},
    );
  }
  if (rawArg is! String) {
    throw mcpValidation('space must be a string space slug or "all"');
  }
  final trimmed = rawArg.trim();
  if (trimmed.isEmpty) {
    throw mcpValidation('space must not be blank');
  }
  if (trimmed.toLowerCase() == 'all') {
    if (!allowAll) {
      throw mcpValidation(
        'space "all" is only valid for read tools',
        hint: 'Pass one explicit space slug for writes.',
      );
    }
    return TaskSpaceScope(
      sessionSpace: sessionSpace,
      explicitSpace: null,
      all: true,
      allowed: const {},
    );
  }
  final slug = normalizeSpaceSlug(trimmed);
  if (slug == null || !registry.contains(slug)) {
    throw _spaceNotFound(slug ?? trimmed.toLowerCase(), registry);
  }
  return TaskSpaceScope(
    sessionSpace: sessionSpace,
    explicitSpace: slug,
    all: false,
    allowed: {slug},
  );
}

Never throwTaskSpaceScope(
  String subject,
  String taskSpace,
  TaskSpaceScope scope,
  SpaceRegistry registry,
) {
  throw McpToolException(
    mcpCodeSpaceScope,
    '$subject belongs to space "$taskSpace" (${registry.nameOf(taskSpace)}); '
        'this call is scoped to ${scope.label}',
    'Pass space: "$taskSpace" explicitly to target that task, or set the '
        'session space with DAYSPARK_SPACE / x-dayspark-space.',
    details: {
      'task_space': taskSpace,
      'session_space': scope.sessionSpace,
      'allowed_spaces': scope.all ? registry.slugs.toList() : scope.allowed.toList(),
    },
  );
}

void requireTaskSpaceAccess(
  RecordRow todo,
  TaskSpaceScope scope,
  SpaceRegistry registry,
  {String? subject}) {
  final space = taskSpaceOfRecord(todo);
  if (!scope.allows(space)) {
    throwTaskSpaceScope(subject ?? 'task ${todo.id}', space, scope, registry);
  }
}

Map<String, Object?> spaceJson(
  Map<String, Object?> summary, {
  String? sessionSpace,
  Map<String, int>? counts,
}) {
  final slug = summary['slug']! as String;
  final count = counts?[slug];
  return <String, Object?>{
    ...summary,
    if (sessionSpace != null) 'is_session_default': slug == sessionSpace,
    if (sessionSpace != null)
      'visible_by_default': slug == sessionSpace || slug == sharedSpaceSlug,
    if (count != null) 'open_task_count': count,
  };
}
