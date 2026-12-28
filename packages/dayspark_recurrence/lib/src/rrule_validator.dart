part of '../dayspark_recurrence.dart';

enum RecurrenceRuleErrorKind { invalid, unsupported }

/// Localized recurrence kinds that RFC 5545 cannot express. They are stored as
/// `X-DS-KIND` components inside the same bare RRULE string so the database,
/// sync payload and DTO shape stay unchanged; older clients reject the unknown
/// component as unsupported instead of silently dropping it.
enum RecurrenceLocalizedKind {
  lunarYearly,
  statutoryWorkday,
  ebbinghaus,
  monthlyNthWeekday,
}

enum RecurrenceSkipFilter { weekend, holiday }

final class RecurrenceRuleException implements Exception {
  const RecurrenceRuleException(this.kind, this.message);

  final RecurrenceRuleErrorKind kind;
  final String message;

  @override
  String toString() => '${kind.name}: $message';
}

/// Lenient RRULE key/value parser for display and read-only fallback.
///
/// Strips an optional leading `RRULE:` (case-insensitive), upper-cases keys
/// and values, and preserves unknown or extension components without throwing.
/// Use [ValidatedRRule.parse] whenever a rule must be validated or expanded.
Map<String, String>? parseRawRRuleParts(String? rrule) {
  if (rrule == null) return null;
  final trimmed = rrule.trim();
  if (trimmed.isEmpty) return null;
  final raw = trimmed.toUpperCase().startsWith('RRULE:')
      ? trimmed.substring(6)
      : trimmed;
  final result = <String, String>{};
  for (final component in raw.split(';')) {
    final index = component.indexOf('=');
    if (index <= 0) continue;
    final name = component.substring(0, index).trim().toUpperCase();
    final value = component.substring(index + 1).trim().toUpperCase();
    if (name.isEmpty) continue;
    result[name] = value;
  }
  return result;
}

/// Parses an RRULE `UNTIL` value (`YYYYMMDD`, `YYYYMMDDTHHMMSSZ`, or ISO-8601)
/// into a local [DateTime], returning `null` when missing or invalid.
DateTime? parseRRuleUntil(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  if (RegExp(r'^\d{8}$').hasMatch(raw)) {
    final year = int.parse(raw.substring(0, 4));
    final month = int.parse(raw.substring(4, 6));
    final day = int.parse(raw.substring(6, 8));
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return date;
  }
  if (RegExp(r'^\d{8}T\d{6}Z$').hasMatch(raw)) {
    final year = int.parse(raw.substring(0, 4));
    final month = int.parse(raw.substring(4, 6));
    final day = int.parse(raw.substring(6, 8));
    final hour = int.parse(raw.substring(9, 11));
    final minute = int.parse(raw.substring(11, 13));
    final second = int.parse(raw.substring(13, 15));
    final utc = DateTime.utc(year, month, day, hour, minute, second);
    if (utc.year != year ||
        utc.month != month ||
        utc.day != day ||
        utc.hour != hour ||
        utc.minute != minute ||
        utc.second != second) {
      return null;
    }
    return utc.toLocal();
  }
  return DateTime.tryParse(raw);
}

final class ValidatedRRule {
  const ValidatedRRule._(
    this.valueType,
    this.canonical,
    this.frequency,
    this.interval,
    this.byDay,
    this.byMonthDay,
    this.count,
    this.until,
    this._untilDate,
    this.localizedKind,
    this.skipFilters,
  );

  static const maximumCount = 10000;
  static const maximumInterval = 1000000;
  static const _maximumInputLength = 512;
  static const _supportedParts = {
    'FREQ',
    'INTERVAL',
    'BYDAY',
    'BYMONTHDAY',
    'COUNT',
    'UNTIL',
    'X-DS-KIND',
    'X-DS-SKIP',
  };
  static const _localizedKinds = {
    'LUNAR_YEARLY': RecurrenceLocalizedKind.lunarYearly,
    'STATUTORY_WORKDAY': RecurrenceLocalizedKind.statutoryWorkday,
    'EBINGHAUS': RecurrenceLocalizedKind.ebbinghaus,
    'MONTHLY_NTH_WEEKDAY': RecurrenceLocalizedKind.monthlyNthWeekday,
  };
  static const _frequencies = ['DAILY', 'WEEKLY', 'MONTHLY', 'YEARLY'];
  static const _weekdayOrder = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  final RecurrenceValueType valueType;
  final String canonical;
  final String frequency;
  final int interval;
  final List<String> byDay;
  final List<int> byMonthDay;
  final int? count;
  final DateTime? until;
  final LocalDate? _untilDate;
  final RecurrenceLocalizedKind? localizedKind;
  final Set<RecurrenceSkipFilter> skipFilters;

  /// True when expansion needs the localized engine path instead of the plain
  /// RFC 5545 library rule.
  bool get hasLocalizedExpansion =>
      localizedKind != null || skipFilters.isNotEmpty;

  factory ValidatedRRule.parse(
    String input, {
    required RecurrenceValueType valueType,
  }) {
    if (input.isEmpty ||
        input.length > _maximumInputLength ||
        input != input.trim() ||
        input.toUpperCase().startsWith('RRULE:')) {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'RRULE is empty, too long, or not a bare RRULE value.',
      );
    }

    final parts = <String, String>{};
    for (final component in input.split(';')) {
      final separator = component.indexOf('=');
      if (separator <= 0 ||
          separator != component.lastIndexOf('=') ||
          separator == component.length - 1) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'Malformed RRULE component.',
        );
      }
      final name = component.substring(0, separator).toUpperCase();
      final value = component.substring(separator + 1).toUpperCase();
      if (!_supportedParts.contains(name)) {
        throw RecurrenceRuleException(
          RecurrenceRuleErrorKind.unsupported,
          'Unsupported RRULE component: $name.',
        );
      }
      if (parts.containsKey(name)) {
        throw RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'Duplicate RRULE component: $name.',
        );
      }
      parts[name] = value;
    }

    final frequency = parts['FREQ'];
    if (frequency == null) {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'FREQ is required.',
      );
    }
    if (!_frequencies.contains(frequency)) {
      throw RecurrenceRuleException(
        RecurrenceRuleErrorKind.unsupported,
        'Unsupported FREQ: $frequency.',
      );
    }
    if (parts.containsKey('COUNT') && parts.containsKey('UNTIL')) {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'COUNT and UNTIL cannot be combined.',
      );
    }

    final interval = _parseInt(
      parts['INTERVAL'] ?? '1',
      name: 'INTERVAL',
      minimum: 1,
      maximum: maximumInterval,
    );
    final count = parts.containsKey('COUNT')
        ? _parseInt(
            parts['COUNT']!,
            name: 'COUNT',
            minimum: 1,
            maximum: maximumCount,
          )
        : null;

    final monthDays = <int>[];
    if (parts.containsKey('BYMONTHDAY')) {
      for (final value in parts['BYMONTHDAY']!.split(',')) {
        final day = _parseInt(
          value,
          name: 'BYMONTHDAY',
          minimum: -31,
          maximum: 31,
          signed: true,
        );
        if (day == 0 || monthDays.contains(day)) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'BYMONTHDAY values must be unique and non-zero.',
          );
        }
        monthDays.add(day);
      }
      if (frequency == 'WEEKLY') {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'BYMONTHDAY is not valid with WEEKLY.',
        );
      }
      monthDays.sort();
    }

    final days = <String>[];
    if (parts.containsKey('BYDAY')) {
      for (final token in parts['BYDAY']!.split(',')) {
        final match = RegExp(
          r'^([+-]?\d{1,2})?(MO|TU|WE|TH|FR|SA|SU)$',
        ).firstMatch(token);
        if (match == null) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'BYDAY contains an invalid weekday entry.',
          );
        }
        final ordinalText = match.group(1);
        if (ordinalText != null) {
          final ordinal = int.parse(ordinalText);
          if (ordinal == 0 || ordinal.abs() > 53) {
            throw const RecurrenceRuleException(
              RecurrenceRuleErrorKind.invalid,
              'BYDAY ordinal must be between -53 and -1 or 1 and 53.',
            );
          }
          if (frequency != 'MONTHLY' && frequency != 'YEARLY') {
            throw const RecurrenceRuleException(
              RecurrenceRuleErrorKind.invalid,
              'Ordinal BYDAY is supported only with MONTHLY or YEARLY.',
            );
          }
        }
        final ordinal = ordinalText == null ? '' : '${int.parse(ordinalText)}';
        days.add('$ordinal${match.group(2)}');
      }
      if (days.toSet().length != days.length) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'BYDAY values must be unique.',
        );
      }
      days.sort((left, right) {
        final leftDay = _weekdayOrder.indexOf(
          left.replaceAll(RegExp(r'^[-+]?\d+'), ''),
        );
        final rightDay = _weekdayOrder.indexOf(
          right.replaceAll(RegExp(r'^[-+]?\d+'), ''),
        );
        final weekday = leftDay.compareTo(rightDay);
        return weekday == 0 ? left.compareTo(right) : weekday;
      });
    }

    DateTime? until;
    LocalDate? untilDate;
    if (parts.containsKey('UNTIL')) {
      final raw = parts['UNTIL']!;
      if (valueType == RecurrenceValueType.date) {
        if (!RegExp(r'^\d{8}$').hasMatch(raw)) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'DATE recurrence UNTIL must use YYYYMMDD.',
          );
        }
        untilDate = _parseDate(raw);
        until = untilDate._calendarCandidate;
      } else {
        if (!RegExp(r'^\d{8}T\d{6}Z$').hasMatch(raw)) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'DATE-TIME recurrence UNTIL must be UTC and end with Z.',
          );
        }
        final fields = raw.substring(0, raw.length - 1);
        final dateTime = DateTime.utc(
          int.parse(fields.substring(0, 4)),
          int.parse(fields.substring(4, 6)),
          int.parse(fields.substring(6, 8)),
          int.parse(fields.substring(9, 11)),
          int.parse(fields.substring(11, 13)),
          int.parse(fields.substring(13, 15)),
        );
        if ('${dateTime.year.toString().padLeft(4, '0')}'
                '${dateTime.month.toString().padLeft(2, '0')}'
                '${dateTime.day.toString().padLeft(2, '0')}T'
                '${dateTime.hour.toString().padLeft(2, '0')}'
                '${dateTime.minute.toString().padLeft(2, '0')}'
                '${dateTime.second.toString().padLeft(2, '0')}Z' !=
            raw) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'UNTIL is not a valid UTC date-time.',
          );
        }
        until = dateTime;
      }
    }

    RecurrenceLocalizedKind? localizedKind;
    final kindRaw = parts['X-DS-KIND'];
    if (kindRaw != null) {
      localizedKind = _localizedKinds[kindRaw];
      if (localizedKind == null) {
        throw RecurrenceRuleException(
          RecurrenceRuleErrorKind.unsupported,
          'Unsupported X-DS-KIND: $kindRaw.',
        );
      }
    }
    final skipFilters = <RecurrenceSkipFilter>{};
    final skipRaw = parts['X-DS-SKIP'];
    if (skipRaw != null) {
      for (final token in skipRaw.split(',')) {
        final filter = switch (token) {
          'WEEKEND' => RecurrenceSkipFilter.weekend,
          'HOLIDAY' => RecurrenceSkipFilter.holiday,
          _ => throw RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'X-DS-SKIP contains an unknown filter.',
          ),
        };
        if (!skipFilters.add(filter)) {
          throw const RecurrenceRuleException(
            RecurrenceRuleErrorKind.invalid,
            'X-DS-SKIP values must be unique.',
          );
        }
      }
    }
    if (localizedKind != null && skipFilters.isNotEmpty) {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'X-DS-SKIP cannot be combined with X-DS-KIND.',
      );
    }
    if (localizedKind != null) {
      final needsDaily =
          localizedKind == RecurrenceLocalizedKind.statutoryWorkday ||
          localizedKind == RecurrenceLocalizedKind.ebbinghaus;
      final needsYearly =
          localizedKind == RecurrenceLocalizedKind.lunarYearly;
      final needsMonthly =
          localizedKind == RecurrenceLocalizedKind.monthlyNthWeekday;
      if ((needsDaily && frequency != 'DAILY') ||
          (needsYearly && frequency != 'YEARLY') ||
          (needsMonthly && frequency != 'MONTHLY')) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'X-DS-KIND does not match FREQ.',
        );
      }
      if (days.isNotEmpty && !needsMonthly || monthDays.isNotEmpty) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'X-DS-KIND cannot be combined with BYDAY or BYMONTHDAY.',
        );
      }
      if (needsMonthly &&
          (days.length != 1 ||
              !RegExp(r'^[1-5](MO|TU|WE|TH|FR|SA|SU)$').hasMatch(days.single))) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'MONTHLY_NTH_WEEKDAY requires one positive ordinal BYDAY (1..5).',
        );
      }
      if ((needsDaily || needsYearly) && interval != 1) {
        throw const RecurrenceRuleException(
          RecurrenceRuleErrorKind.invalid,
          'X-DS-KIND does not support INTERVAL other than 1.',
        );
      }
    }

    final canonicalParts = <String>['FREQ=$frequency'];
    if (parts.containsKey('INTERVAL')) canonicalParts.add('INTERVAL=$interval');
    if (days.isNotEmpty) canonicalParts.add('BYDAY=${days.join(',')}');
    if (monthDays.isNotEmpty) {
      canonicalParts.add('BYMONTHDAY=${monthDays.join(',')}');
    }
    if (count != null) canonicalParts.add('COUNT=$count');
    if (parts.containsKey('UNTIL')) {
      canonicalParts.add('UNTIL=${parts['UNTIL']}');
    }
    if (localizedKind != null) {
      final wire = _localizedKinds.entries
          .firstWhere((entry) => entry.value == localizedKind)
          .key;
      canonicalParts.add('X-DS-KIND=$wire');
    }
    if (skipFilters.isNotEmpty) {
      final ordered = [
        if (skipFilters.contains(RecurrenceSkipFilter.weekend)) 'WEEKEND',
        if (skipFilters.contains(RecurrenceSkipFilter.holiday)) 'HOLIDAY',
      ];
      canonicalParts.add('X-DS-SKIP=${ordered.join(',')}');
    }

    final result = ValidatedRRule._(
      valueType,
      canonicalParts.join(';'),
      frequency,
      interval,
      List.unmodifiable(days),
      List.unmodifiable(monthDays),
      count,
      until,
      untilDate,
      localizedKind,
      Set.unmodifiable(skipFilters),
    );
    try {
      rrule.RecurrenceRule.fromString('RRULE:${result._libraryText}');
    } on FormatException catch (error) {
      throw RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        error.message,
      );
    } on RangeError catch (error) {
      throw RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        error.message.toString(),
      );
    }
    return result;
  }

  String get _libraryText {
    final parts = canonical
        .split(';')
        .where((part) => !part.startsWith('X-DS-'))
        .toList();
    if (valueType == RecurrenceValueType.dateTime && until != null) {
      parts.removeWhere((part) => part.startsWith('UNTIL='));
    }
    return parts.join(';');
  }

  rrule.RecurrenceRule toLibraryRule() =>
      rrule.RecurrenceRule.fromString('RRULE:$_libraryText');

  /// Library rule without COUNT, used when a skip filter decides which
  /// candidates count toward COUNT. UNTIL stays so bounded iteration stops.
  rrule.RecurrenceRule toLibraryRuleOmittingCount() {
    final parts = _libraryText
        .split(';')
        .where((part) => !part.startsWith('COUNT='))
        .join(';');
    return rrule.RecurrenceRule.fromString('RRULE:$parts');
  }

  static int _parseInt(
    String value, {
    required String name,
    required int minimum,
    required int maximum,
    bool signed = false,
  }) {
    final valid = RegExp(signed ? r'^-?\d+$' : r'^\d+$').hasMatch(value);
    final parsed = valid ? int.tryParse(value) : null;
    if (parsed == null || parsed < minimum || parsed > maximum) {
      throw RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        '$name is outside its supported range.',
      );
    }
    return parsed;
  }

  static LocalDate _parseDate(String value) {
    try {
      return LocalDate(
        int.parse(value.substring(0, 4)),
        int.parse(value.substring(4, 6)),
        int.parse(value.substring(6, 8)),
      );
    } on ArgumentError {
      throw const RecurrenceRuleException(
        RecurrenceRuleErrorKind.invalid,
        'UNTIL contains an invalid calendar date.',
      );
    }
  }
}
