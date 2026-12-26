/// Explicit spaces that hold tasks and bind an agent session to one context.
///
/// Every task belongs to exactly one space. Two spaces are built in:
/// [personalSpaceSlug] (the default daily/personal space) and
/// [sharedSpaceSlug] (an explicit shared inbox visible to every agent session).
/// Human-created project spaces use their own stable slug.
const String personalSpaceSlug = 'personal';
const String sharedSpaceSlug = 'shared';

/// Kind values stored on space records.
const String spaceKindPersonal = 'personal';
const String spaceKindShared = 'shared';
const String spaceKindProject = 'project';

const String personalSpaceId = 'space-personal';
const String sharedSpaceId = 'space-shared';
const String personalSpaceName = 'Personal';
const String sharedSpaceName = 'Shared';
const String sharedSpaceDescription = 'Shared inbox visible to every space';

/// Normalizes a space identifier into its stable lowercase slug.
String? normalizeSpaceSlug(String raw) {
  var slug = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
      .replaceAll(RegExp(r'-{2,}'), '-')
      .replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
  if (slug.isEmpty) return null;
  if (slug.length > 48) {
    slug = slug.substring(0, 48).replaceAll(RegExp(r'[-.]+$'), '');
  }
  return slug.isEmpty ? null : slug;
}

bool isBuiltInSpaceSlug(String slug) =>
    slug == personalSpaceSlug || slug == sharedSpaceSlug;

/// Formats a space slug into a display name when no registry record exists.
String spaceDisplayName(String slug) => switch (slug) {
      personalSpaceSlug => personalSpaceName,
      sharedSpaceSlug => sharedSpaceName,
      _ => slug,
    };
