/// §14.3 relevance tiers, lowest first.
///
/// Kept as constants so the SQL ranking and the in-memory ranking of a page
/// cannot drift apart: the DAO orders by a SQL `CASE` built from these
/// numbers, and re-sorting a joined page uses the same ones.
abstract final class SearchTier {
  static const int none = 0;
  static const int notes = 1;
  static const int location = 2;
  static const int tagOrCalendar = 3;
  static const int titleContains = 4;
  static const int titlePrefix = 5;
  static const int exactTitle = 6;
}

/// Lower-cases ASCII `A-Z` only, matching SQLite's built-in `lower()`.
///
/// The DAOs compare `lower(column) LIKE pattern`, and SQLite's `lower()` maps
/// only ASCII upper-case letters. Dart's `toLowerCase()` folds all Unicode
/// letters, so a fullwidth query `ＰＤＦ` became `ｐｄｆ` here while the column
/// stayed `ＰＤＦ` in SQL: searching for text that is in the row verbatim then
/// matched nothing. Keep both sides on the same ASCII-only rule.
String asciiLowerCase(String value) {
  final codes = value.codeUnits;
  List<int>? out;
  for (var i = 0; i < codes.length; i++) {
    final c = codes[i];
    if (c >= 0x41 && c <= 0x5A) {
      out ??= List<int>.of(codes);
      out[i] = c + 0x20;
    }
  }
  return out == null ? value : String.fromCharCodes(out);
}

/// The LIKE patterns a query produces, with SQL wildcards escaped so a title
/// containing `%` or `_` is searched for literally.
class SearchPattern {
  SearchPattern(String query)
    : needle = asciiLowerCase(query.trim()),
      contains = '%${_escape(asciiLowerCase(query.trim()))}%',
      prefix = '${_escape(asciiLowerCase(query.trim()))}%';

  final String needle;

  /// `%needle%`
  final String contains;

  /// `needle%`
  final String prefix;

  static String _escape(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');
}

/// The `ESCAPE` character the DAOs pair with [SearchPattern].
const String kSearchLikeEscape = r'\';

/// The in-memory half of §14.3 for rows found through a joined tag/calendar
/// name: the DAO already ranked them, but a page assembled on the client may
/// mix tiers, so it is re-sorted with the same rules.
int searchTierOf({
  required String title,
  required String? notes,
  required String? location,
  required bool tagOrCalendarHit,
  required String query,
}) {
  final needle = asciiLowerCase(query.trim());
  if (needle.isEmpty) return SearchTier.none;
  final lowerTitle = asciiLowerCase(title);
  if (lowerTitle == needle) return SearchTier.exactTitle;
  if (lowerTitle.startsWith(needle)) return SearchTier.titlePrefix;
  if (lowerTitle.contains(needle)) return SearchTier.titleContains;
  if (tagOrCalendarHit) return SearchTier.tagOrCalendar;
  if (location != null && asciiLowerCase(location).contains(needle)) {
    return SearchTier.location;
  }
  if (notes != null && asciiLowerCase(notes).contains(needle)) {
    return SearchTier.notes;
  }
  return SearchTier.none;
}
