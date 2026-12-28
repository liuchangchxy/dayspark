/// Inline `#tag` parsing for composer titles.
///
/// Pure text functions: they never write to the database. A token is `#`
/// followed by 1–50 non-space, non-`#`, non-punctuation characters. Tokens
/// followed by whitespace (or at the very end of the text when saving) are
/// completed tags; a trailing `#partial` with no whitespace after it is the
/// query the suggestion row reacts to.
library;

final RegExp _tagToken = RegExp(r'#([^\s#，,。.;；!！?？]{1,50})');
final RegExp _trailingQuery = RegExp(r'#([^\s#，,。.;；!！?？]*)$');

class R9InlineTagParse {
  const R9InlineTagParse({required this.cleanTitle, required this.names});

  /// The title with every `#tag` token removed and whitespace collapsed.
  final String cleanTitle;

  /// Tag names in first-seen order, without duplicates (case-insensitive).
  final List<String> names;
}

/// Extracts every `#tag` token from [title], including a trailing partial one.
R9InlineTagParse parseR9InlineTags(String title) {
  final names = <String>[];
  final seen = <String>{};
  for (final match in _tagToken.allMatches(title)) {
    final name = match.group(1)!;
    if (seen.add(name.toLowerCase())) names.add(name);
  }
  final clean = title
      .replaceAll(_tagToken, ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return R9InlineTagParse(cleanTitle: clean, names: names);
}

/// The `#partial` the caret is currently inside, or null when the title does
/// not end with an unfinished tag. `#` alone returns an empty string.
String? r9InlineTagQuery(String title) {
  final match = _trailingQuery.firstMatch(title);
  if (match == null) return null;
  // A `#` inside a word (C#) only counts when at the start or after space.
  final start = match.start;
  if (start > 0 && title[start - 1].trim().isNotEmpty) return null;
  return match.group(1)!;
}

/// Replaces the trailing `#partial` with `#name ` (or drops it when [name] is
/// null). Returns the original text when there is no trailing query.
String r9CompleteInlineTag(String title, String? name) {
  final match = _trailingQuery.firstMatch(title);
  if (match == null) return title;
  final prefix = title.substring(0, match.start);
  if (name == null) return prefix;
  return '$prefix#$name ';
}

/// Completed tags already followed by whitespace, for chip display.
List<String> r9CompletedInlineTags(String title) {
  final names = <String>[];
  final seen = <String>{};
  for (final match in _tagToken.allMatches(title)) {
    if (match.end >= title.length) continue;
    if (title[match.end].trim().isEmpty) {
      final name = match.group(1)!;
      if (seen.add(name.toLowerCase())) names.add(name);
    }
  }
  return names;
}

/// Removes one completed `#name` token from [title], keeping the rest.
String r9RemoveInlineTag(String title, String name) {
  final target = name.toLowerCase();
  final buffer = StringBuffer();
  var cursor = 0;
  for (final match in _tagToken.allMatches(title)) {
    if (match.end < title.length &&
        title[match.end].trim().isEmpty &&
        match.group(1)!.toLowerCase() == target) {
      buffer.write(title.substring(cursor, match.start));
      cursor = match.end;
    }
  }
  buffer.write(title.substring(cursor));
  return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}
