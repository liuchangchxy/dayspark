/// Natural-language hints for the R9 composer.
///
/// Ported from the frozen prototype's `parseNLP` (composer.js) and extended
/// with a table-driven rule set (benchmark P2-5). The contract is deliberately
/// narrow: this never writes anything and never imports storage. It turns a
/// title such as 「明天下午三点交周报」 or 「每周一上午十点例会」 into a
/// *suggestion* the composer offers as a chip, and the user decides whether to
/// apply it.
///
/// Three rules are load-bearing and must survive every extension:
///  * every phrase resolves against one explicit [base] day, never the system
///    clock read in the middle of a parse;
///  * an impossible date, clock or repeat ("2 月 31 日", "25:00", "每月 32 号")
///    is reported as an error and never clamped or wrapped into a real value;
///  * an ambiguous phrase ("3/4", a weekday that is today) yields the primary
///    reading plus explicit alternatives instead of silently guessing.
library;

/// One parse result. [date] and [hour]/[minute] are null when the text did not
/// name them; [dateError]/[timeError]/[repeatError] carry the reason a phrase
/// was rejected.
class R9NlpResult {
  const R9NlpResult({
    this.date,
    this.hour,
    this.minute,
    this.remindMinutes,
    this.repeatRule,
    this.dateError,
    this.timeError,
    this.repeatError,
    this.alternatives = const [],
    this.dateFromRepeat = false,
  });

  final DateTime? date;
  final int? hour;
  final int? minute;
  final int? remindMinutes;

  /// The bare RRULE the text asked for ("每天" → `FREQ=DAILY`). A suggestion
  /// only; nothing is written until the user applies it.
  final String? repeatRule;
  final String? dateError;
  final String? timeError;
  final String? repeatError;

  /// Other plausible readings of an ambiguous date ("3/4", a weekday that is
  /// today). The primary result stays first; these are offered as extra chips
  /// instead of guessing. Each alternative carries the same clock, reminder
  /// and repeat as the primary result.
  final List<R9NlpResult> alternatives;

  /// True when [date] is only the anchor derived from [repeatRule] ("每天"
  /// starts today), not a day the text named.
  final bool dateFromRepeat;

  bool get hasDate => date != null;
  bool get hasTime => hour != null;
  bool get hasRepeat => repeatRule != null;
  bool get isUsable =>
      (hasDate || hasTime || hasRepeat) &&
      dateError == null &&
      timeError == null &&
      repeatError == null;
}

bool _isRealDate(int year, int month, int day) {
  if (month < 1 || month > 12 || day < 1) return false;
  final probe = DateTime(year, month, day);
  return probe.year == year && probe.month == month && probe.day == day;
}

DateTime _addDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

int _mondayIndex(DateTime day) => (day.weekday + 6) % 7;

/// The [day]th of the month [months] after [base], or null when that month
/// has no such day. [clamp] is only for relative month phrases ("下个月",
/// "3 个月后") where the day itself was never named; explicit dates never
/// clamp.
DateTime? _shiftMonths(DateTime base, int months, int day, {bool clamp = false}) {
  final total = base.year * 12 + (base.month - 1) + months;
  final year = total ~/ 12;
  final month = total % 12 + 1;
  if (_isRealDate(year, month, day)) return DateTime(year, month, day);
  if (!clamp) return null;
  return DateTime(year, month, _lastDayOfMonth(year, month));
}

int _lastDayOfMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Resolves an explicit month/day without a year: this year when still ahead
/// (today counts as ahead), otherwise next year.
DateTime? _resolveMonthDay(DateTime base, int month, int day) {
  if (!_isRealDate(base.year, month, day)) return null;
  final candidate = DateTime(base.year, month, day);
  final today = DateTime(base.year, base.month, base.day);
  if (candidate.isBefore(today)) {
    if (_isRealDate(base.year + 1, month, day)) {
      return DateTime(base.year + 1, month, day);
    }
    return null;
  }
  return candidate;
}

// ── Sentence patterns shared with the AI proposal engine ────────────────────
//
// These are *language-parsing* patterns, not user-facing copy: they recognise
// Chinese phrasing in whatever the user typed. They live beside `parseR9Nlp`
// so the two readers of the same sentence stay in one file.

/// Words that make a sentence read as an event rather than a to-do.
final RegExp r9EventPhrase = RegExp(r'日程|会议|评审|约|活动|聚会|班|会');

/// A leading object-type prefix ("创建待办：…") that is not part of the title.
final RegExp r9TypePrefixPhrase =
    RegExp(r'^(创建|新建|安排|添加)?\s*(待办|日程|任务)\s*[:：]?\s*');

/// A date phrase that is not part of the title. Longer phrases come first so
/// "下个月底" is removed whole rather than as "月".
final RegExp r9DatePhrase = RegExp(
  r'(?:\d{1,4}\s*年\s*\d{1,2}\s*月\s*\d{1,2}\s*[日号]?'
  r'|\d{4}\s*[/-]\s*\d{1,2}\s*[/-]\s*\d{1,2}'
  r'|\d{1,2}\s*月\s*\d{1,2}\s*[日号]'
  r'|[\d一二两三四五六七八九十]+\s*(?:天|个?(?:周|星期|月))后'
  r'|(?:下下|下|本|这)个?月(?:底|末|\s*\d{1,2}\s*[日号])?'
  r'|(?<!每)(?:下下|下|本|这)?周[一二三四五六日天]'
  r'|下+周末|周末|下+周'
  r'|月底|月末|年底|年末'
  r'|(?<![\d/])\d{1,2}/\d{1,2}(?![\d/])'
  r'|大后天|后天|明天|明日|今天|今日|明早|明晚|今晚|今早|明晨'
  r'|\d{1,2}\s*[日号])',
);

/// A clock phrase that is not part of the title.
final RegExp r9ClockPhrase = RegExp(
  r'(?:上午|下午|晚上|中午|早上|傍晚|夜里|凌晨|深夜)?\s*'
  r'[\d一二两三四五六七八九十零]+\s*'
  r'(?:[:：]\s*[\d一二两三四五六七八九十零]{1,2}'
  r'|(?:点|时)(?:\s*(?:半|一刻|三刻|整|[\d一二两三四五六七八九十零]{1,3}\s*分?))?)',
);

/// A repeat phrase ("每天", "每周一", "每月 5 号", "工作日") that is not part
/// of the title.
final RegExp r9RepeatPhrase = RegExp(
  r'(?:每个?)?法定工作日'
  r'|(?:每个?)?工作日'
  r'|(?:每)?(?:周|星期)[一1](?:到|至|-|~)(?:周|星期)?[五5]'
  r'|每(?:周|星期|礼拜)[一二三四五六日天]'
  r'|每(?:隔)?[\d一二两三四五六七八九十]+\s*(?:天|周|星期|个月|年)'
  r'|每(?:周|星期|礼拜)'
  r'|每(?:个)?月\s*的?\s*[\d一二两三四五六七八九十]+\s*[日号]'
  r'|每(?:个)?月(?:最后一天|底|末)?'
  r'|每(?:天|日)|天天'
  r'|每年',
);

/// Everything from a reminder clause onward is a hint, not a title.
final RegExp r9ReminderTailPhrase = RegExp(r'提醒我?.*$');

/// Sentence punctuation becomes whitespace in a title.
final RegExp r9PunctuationPhrase = RegExp(r'[，,。；;]');

/// A leading preposition/verb ("给/为/帮 …").
final RegExp r9LeadPreposition = RegExp(r'^(给|为|帮)\s*');

/// A trailing hint word ("提前/记得/到时").
final RegExp r9TailNoise = RegExp(r'(提前|记得|到时)\s*$');

/// A place phrase ("在会议室 A" / "医院").
final RegExp r9LocationPhrase =
    RegExp(r'(?:在\s*)?((?:会议室|办公室|医院|家)(?:\s?[A-Za-z0-9]+)?)');

/// English date phrase ("today", "tomorrow", "next Monday", "Dec 10").
final RegExp r9DatePhraseEn = RegExp(
  r'\b(day after tomorrow|tomorrow|today|next\s+(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*|'
  r'(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}(?:st|nd|rd|th)?)\b',
  caseSensitive: false,
);

/// English clock phrase ("at 3pm", "15:30", "9 am").
final RegExp r9ClockPhraseEn = RegExp(
  r'\b(?:at\s+)?\d{1,2}(?::\d{2})?\s*(?:am|pm)\b|\b(?:at\s+)?\d{1,2}:\d{2}\b',
  caseSensitive: false,
);

/// English repeat phrase ("every day", "every Monday", "weekdays").
final RegExp r9RepeatPhraseEn = RegExp(
  r'\b(?:every\s+(?:day|week|month|year|weekdays|weekday|'
  r'mon(?:day)?s?|tue(?:sday)?s?|wed(?:nesday)?s?|thu(?:rsday)?s?|'
  r'fri(?:day)?s?|sat(?:urday)?s?|sun(?:day)?s?)'
  r'|daily|weekly|monthly|yearly|annually|weekdays)\b',
  caseSensitive: false,
);

/// English reminder clause ("remind me 15 minutes before").
final RegExp r9ReminderPhraseEn = RegExp(
  r'\b(?:and\s+)?remind(?:\s+me)?\b.*$',
  caseSensitive: false,
);

const _weekdayNames = <String, int>{
  '一': 1,
  '二': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '日': 7,
  '天': 7,
};

const _weekdayCodes = <String>[
  'MO',
  'TU',
  'WE',
  'TH',
  'FR',
  'SA',
  'SU',
];

const _cnDigits = <String, int>{
  '零': 0,
  '一': 1,
  '二': 2,
  '两': 2,
  '三': 3,
  '四': 4,
  '五': 5,
  '六': 6,
  '七': 7,
  '八': 8,
  '九': 9,
  '十': 10,
};

int _cnNumber(String raw) {
  if (RegExp(r'^\d+$').hasMatch(raw)) return int.parse(raw);
  if (raw.length == 1) return _cnDigits[raw] ?? -1;
  if (raw.length == 2 && raw[0] == '零') return _cnDigits[raw[1]] ?? 0;
  if (raw.length == 2 && raw[0] == '十') return 10 + (_cnDigits[raw[1]] ?? 0);
  if (raw.length == 2 && raw[1] == '十') return (_cnDigits[raw[0]] ?? 0) * 10;
  if (raw.length == 3 && raw[1] == '十') {
    return (_cnDigits[raw[0]] ?? 0) * 10 + (_cnDigits[raw[2]] ?? 0);
  }
  return -1;
}

class _DateParse {
  const _DateParse(this.date, {this.alternatives = const [], this.error});
  final DateTime? date;
  final List<DateTime> alternatives;
  final String? error;
}

_DateParse _parseDate(String source, DateTime base) {
  final today = DateTime(base.year, base.month, base.day);

  // Relative day words.
  const relative = <(String, int)>[
    ('大后天', 3),
    ('后天', 2),
    ('明天', 1),
    ('明日', 1),
    ('今天', 0),
    ('今日', 0),
  ];
  for (final (word, offset) in relative) {
    if (source.contains(word)) return _DateParse(_addDays(base, offset));
  }

  // N 天后 / N 周后 / N 个月后.
  final offset = RegExp(
    r'([\d一二两三四五六七八九十]+)\s*(天|个?(?:周|星期|月))后',
  ).firstMatch(source);
  if (offset != null) {
    final amount = _cnNumber(offset.group(1)!);
    final unit = offset.group(2)!;
    if (amount <= 0 || amount > 36500) {
      return _DateParse(null, error: offset.group(0)!.trim());
    }
    if (unit == '天') return _DateParse(_addDays(base, amount));
    if (unit.endsWith('周') || unit.endsWith('星期')) {
      return _DateParse(_addDays(base, amount * 7));
    }
    return _DateParse(_shiftMonths(base, amount, base.day, clamp: true)!);
  }

  // Explicit year-month-day (「2026年12月20日」「2026/12/20」「2026-12-20」).
  final ymd = RegExp(
    r'(\d{4})\s*(?:年\s*|[/-]\s*)(\d{1,2})\s*(?:月\s*|[/-]\s*)(\d{1,2})\s*[日号]?',
  ).firstMatch(source);
  if (ymd != null) {
    final year = int.parse(ymd.group(1)!);
    final month = int.parse(ymd.group(2)!);
    final day = int.parse(ymd.group(3)!);
    return _isRealDate(year, month, day)
        ? _DateParse(DateTime(year, month, day))
        : _DateParse(null, error: ymd.group(0)!.trim());
  }

  // Month-day without a year: roll forward to next year when already passed.
  final md = RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]').firstMatch(source);
  if (md != null) {
    final month = int.parse(md.group(1)!);
    final day = int.parse(md.group(2)!);
    final resolved = _resolveMonthDay(base, month, day);
    return resolved != null
        ? _DateParse(resolved)
        : _DateParse(null, error: md.group(0)!.trim());
  }

  // Numeric month/day (「3/4」). Chinese order is month first; when both
  // orders are real dates the day-first reading is offered as a candidate.
  final slash = RegExp(
    r'(?<![\d/])(\d{1,2})\s*/\s*(\d{1,2})(?![\d/])',
  ).firstMatch(source);
  if (slash != null) {
    final month = int.parse(slash.group(1)!);
    final day = int.parse(slash.group(2)!);
    final primary = _resolveMonthDay(base, month, day);
    if (primary == null) {
      return _DateParse(null, error: slash.group(0)!.trim());
    }
    final alternatives = <DateTime>[];
    if (month != day) {
      final swapped = _resolveMonthDay(base, day, month);
      if (swapped != null && swapped != primary) alternatives.add(swapped);
    }
    return _DateParse(primary, alternatives: alternatives);
  }

  // Month-relative with an explicit day (「下个月5号」「本月15日」).
  final monthDay = RegExp(
    r'(下下|下|本|这)个?月\s*(\d{1,2})\s*[日号]',
  ).firstMatch(source);
  if (monthDay != null) {
    final months = switch (monthDay.group(1)) {
      '下下' => 2,
      '下' => 1,
      _ => 0,
    };
    final day = int.parse(monthDay.group(2)!);
    final shifted = _shiftMonths(base, months, day);
    return shifted != null
        ? _DateParse(shifted)
        : _DateParse(null, error: monthDay.group(0)!.trim());
  }

  // Month end / year end (「月底」「下个月底」「年底」).
  final monthEnd = RegExp(r'(下下|下)?个?月(?:底|末)').firstMatch(source);
  if (monthEnd != null) {
    final months = switch (monthEnd.group(1)) {
      '下下' => 2,
      '下' => 1,
      _ => 0,
    };
    final total = base.year * 12 + (base.month - 1) + months;
    final year = total ~/ 12;
    final month = total % 12 + 1;
    return _DateParse(DateTime(year, month, _lastDayOfMonth(year, month)));
  }
  if (RegExp(r'年底|年末').hasMatch(source)) {
    return _DateParse(DateTime(base.year, 12, 31));
  }

  // Next month on the same day of month.
  final nextMonth = RegExp(r'(下下|下)个?月').firstMatch(source);
  if (nextMonth != null) {
    final months = nextMonth.group(1) == '下下' ? 2 : 1;
    return _DateParse(_shiftMonths(base, months, base.day, clamp: true)!);
  }

  // Weekday phrases.
  final weekday = RegExp(r'(下下|下)?周([一二三四五六日天])').firstMatch(source);
  if (weekday != null) {
    final target = _weekdayNames[weekday.group(2)]!;
    final prefix = weekday.group(1);
    if (prefix != null) {
      final weeks = prefix == '下下' ? 2 : 1;
      final nextMonday = _addDays(base, weeks * 7 - _mondayIndex(base));
      return _DateParse(_addDays(nextMonday, target - 1));
    }
    final delta = (target - base.weekday + 7) % 7;
    if (delta == 0) {
      // Said on that weekday: today and the same day next week are both
      // honest readings, so offer both rather than guessing.
      return _DateParse(today, alternatives: [_addDays(base, 7)]);
    }
    return _DateParse(_addDays(base, delta));
  }
  if (source.contains('周末')) {
    final saturday = _addDays(base, (6 - base.weekday + 7) % 7);
    if (RegExp(r'下+周末').hasMatch(source)) {
      return _DateParse(_addDays(saturday, 7));
    }
    if (base.weekday == 7) {
      // Sunday: the weekend is today, and the coming Saturday is the other
      // reading.
      return _DateParse(today, alternatives: [saturday]);
    }
    return _DateParse(saturday);
  }
  final bareWeek = RegExp(r'(下下|下)周').firstMatch(source);
  if (bareWeek != null) {
    final weeks = bareWeek.group(1) == '下下' ? 2 : 1;
    return _DateParse(_addDays(base, weeks * 7 - _mondayIndex(base)));
  }

  // Bare day-of-month: this month if still ahead, else the next real month.
  final bareDay = RegExp(r'(\d{1,2})\s*[日号]').firstMatch(source);
  if (bareDay != null) {
    final day = int.parse(bareDay.group(1)!);
    final thisMonth = _isRealDate(base.year, base.month, day)
        ? DateTime(base.year, base.month, day)
        : null;
    if (thisMonth == null) {
      return _DateParse(null, error: bareDay.group(0)!.trim());
    }
    if (!thisMonth.isBefore(today)) return _DateParse(thisMonth);
    for (var step = 1; step <= 12; step++) {
      final shifted = _shiftMonths(base, step, day);
      if (shifted != null) return _DateParse(shifted);
    }
    return _DateParse(null, error: bareDay.group(0)!.trim());
  }

  // English fallbacks, so the same affordance works in the English UI.
  final lower = source.toLowerCase();
  final englishRelative = <(RegExp, int)>[
    (RegExp(r'\bday after tomorrow\b'), 2),
    (RegExp(r'\btomorrow\b'), 1),
    (RegExp(r'\btoday\b'), 0),
  ];
  for (final (pattern, offset) in englishRelative) {
    if (pattern.hasMatch(lower)) return _DateParse(_addDays(base, offset));
  }
  final englishWeekday = RegExp(
    r'\bnext\s+(mon|tue|wed|thu|fri|sat|sun)[a-z]*\b',
  ).firstMatch(lower);
  if (englishWeekday != null) {
    const target = <String, int>{
      'mon': 1,
      'tue': 2,
      'wed': 3,
      'thu': 4,
      'fri': 5,
      'sat': 6,
      'sun': 7,
    };
    final weekday = target[englishWeekday.group(1)!]!;
    final nextMonday = _addDays(base, 7 - _mondayIndex(base));
    return _DateParse(_addDays(nextMonday, weekday - 1));
  }

  return const _DateParse(null);
}

class _RepeatParse {
  const _RepeatParse(this.rule, {this.error});
  final String? rule;
  final String? error;
}

String _byDayRule(List<int> weekdays) {
  final ordered = [...weekdays]..sort();
  final codes = ordered.map((day) => _weekdayCodes[day - 1]).join(',');
  return 'FREQ=WEEKLY;BYDAY=$codes';
}

_RepeatParse _parseRepeat(String source) {
  // Localized kinds first: 「法定工作日」 must not fall into 「工作日」.
  if (RegExp(r'(?:每个?)?法定工作日').hasMatch(source)) {
    return const _RepeatParse('FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY');
  }
  if (RegExp(r'(?:每个?)?工作日').hasMatch(source)) {
    return _RepeatParse(_byDayRule(const [1, 2, 3, 4, 5]));
  }
  // 「每周一到周五」「周一至周五」.
  if (RegExp(
    r'(?:每)?(?:周|星期)[一1](?:到|至|-|~)(?:周|星期)?[五5]',
  ).hasMatch(source)) {
    return _RepeatParse(_byDayRule(const [1, 2, 3, 4, 5]));
  }
  final singleDay = RegExp(r'每(?:周|星期|礼拜)([一二三四五六日天])').firstMatch(
    source,
  );
  if (singleDay != null) {
    return _RepeatParse(_byDayRule([_weekdayNames[singleDay.group(1)]!]));
  }
  final interval = RegExp(
    r'每(?:隔)?([\d一二两三四五六七八九十]+)\s*(天|周|星期|个月|年)',
  ).firstMatch(source);
  if (interval != null) {
    final amount = _cnNumber(interval.group(1)!);
    if (amount <= 0 || amount > 1000) {
      return _RepeatParse(null, error: interval.group(0)!.trim());
    }
    final unit = interval.group(2)!;
    final freq = switch (unit) {
      '天' => 'DAILY',
      '周' || '星期' => 'WEEKLY',
      '个月' => 'MONTHLY',
      _ => 'YEARLY',
    };
    return _RepeatParse(
      amount == 1 ? 'FREQ=$freq' : 'FREQ=$freq;INTERVAL=$amount',
    );
  }
  if (RegExp(r'每(?:周|星期|礼拜)').hasMatch(source)) {
    return const _RepeatParse('FREQ=WEEKLY');
  }
  if (RegExp(r'每(?:天|日)|天天').hasMatch(source)) {
    return const _RepeatParse('FREQ=DAILY');
  }
  if (RegExp(r'每(?:个)?月\s*的?\s*[\d一二两三四五六七八九十]+\s*[日号]').hasMatch(
    source,
  )) {
    final monthDay = RegExp(
      r'每(?:个)?月\s*的?\s*([\d一二两三四五六七八九十]+)\s*[日号]',
    ).firstMatch(source)!;
    final day = _cnNumber(monthDay.group(1)!);
    if (day < 1 || day > 31) {
      return _RepeatParse(null, error: monthDay.group(0)!.trim());
    }
    return _RepeatParse('FREQ=MONTHLY;BYMONTHDAY=$day');
  }
  if (RegExp(r'每(?:个)?月(?:最后一天|底|末)').hasMatch(source)) {
    return const _RepeatParse('FREQ=MONTHLY;BYMONTHDAY=-1');
  }
  if (RegExp(r'每(?:个)?月').hasMatch(source)) {
    return const _RepeatParse('FREQ=MONTHLY');
  }
  if (RegExp(r'每年').hasMatch(source)) {
    return const _RepeatParse('FREQ=YEARLY');
  }

  // English repeat words.
  final lower = source.toLowerCase();
  if (RegExp(r'\bevery\s+weekdays?\b|\bweekdays\b').hasMatch(lower)) {
    return _RepeatParse(_byDayRule(const [1, 2, 3, 4, 5]));
  }
  final englishDay = RegExp(
    r'\bevery\s+(mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|'
    r'fri(?:day)?|sat(?:urday)?|sun(?:day)?)\b',
  ).firstMatch(lower);
  if (englishDay != null) {
    const target = <String, int>{
      'mon': 1,
      'tue': 2,
      'wed': 3,
      'thu': 4,
      'fri': 5,
      'sat': 6,
      'sun': 7,
    };
    return _RepeatParse(_byDayRule([target[englishDay.group(1)!.substring(0, 3)]!]));
  }
  if (RegExp(r'\bevery\s+day\b|\bdaily\b').hasMatch(lower)) {
    return const _RepeatParse('FREQ=DAILY');
  }
  if (RegExp(r'\bevery\s+week\b|\bweekly\b').hasMatch(lower)) {
    return const _RepeatParse('FREQ=WEEKLY');
  }
  if (RegExp(r'\bevery\s+month\b|\bmonthly\b').hasMatch(lower)) {
    return const _RepeatParse('FREQ=MONTHLY');
  }
  if (RegExp(r'\bevery\s+year\b|\byearly\b|\bannually\b').hasMatch(lower)) {
    return const _RepeatParse('FREQ=YEARLY');
  }
  return const _RepeatParse(null);
}

/// The first day a repeat rule can start from when the sentence named a
/// cadence but no day ("每周一例会" → next Monday, "每月5号" → next 5th).
DateTime? _repeatAnchor(DateTime base, String rule) {
  final parts = <String, String>{};
  for (final chunk in rule.split(';')) {
    final eq = chunk.indexOf('=');
    if (eq > 0) parts[chunk.substring(0, eq)] = chunk.substring(eq + 1);
  }
  final freq = parts['FREQ'];
  final byDay = parts['BYDAY'];
  final byMonthDay = parts['BYMONTHDAY'];
  final today = DateTime(base.year, base.month, base.day);
  if (byDay != null) {
    final days = byDay.split(',').map((code) {
      final index = _weekdayCodes.indexOf(code);
      return index < 0 ? null : index + 1;
    }).whereType<int>().toList();
    if (days.isEmpty) return today;
    for (var delta = 0; delta < 7; delta++) {
      if (days.contains(_addDays(base, delta).weekday)) {
        return _addDays(base, delta);
      }
    }
    return today;
  }
  if (freq == 'MONTHLY' && byMonthDay != null) {
    final day = int.tryParse(byMonthDay);
    if (day == -1) {
      return DateTime(base.year, base.month, _lastDayOfMonth(base.year, base.month));
    }
    if (day != null && day > 0) {
      for (var step = 0; step <= 12; step++) {
        final shifted = _shiftMonths(base, step, day);
        if (shifted != null && !shifted.isBefore(today)) return shifted;
      }
    }
  }
  return today;
}

/// Parses [text] against [base]. [forEvent] only affects which kind of object
/// the suggestion is for; the fields are the same.
R9NlpResult? parseR9Nlp(
  String text, {
  required DateTime base,
  bool forEvent = false,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;

  // 「今晚/明早」 are a day plus a period in one word; expand them so the
  // date and clock rules only ever see the long form.
  final source = trimmed
      .replaceAll('今晚', '今天 晚上')
      .replaceAll('今早', '今天 早上')
      .replaceAll('明晚', '明天 晚上')
      .replaceAll('明早', '明天 早上')
      .replaceAll('明晨', '明天 早上');

  // Repeat words are read first and removed before date/clock parsing, so
  // 「每周一」 is a cadence rather than "next Monday" and 「每月5号」 does not
  // also become a one-off deadline on the 5th.
  final parsedRepeat = _parseRepeat(source);
  final repeatRule = parsedRepeat.rule;
  final repeatError = parsedRepeat.error;
  final cleaned = source
      .replaceAll(r9RepeatPhrase, ' ')
      .replaceAll(r9RepeatPhraseEn, ' ');

  final parsedDate = _parseDate(cleaned, base);
  var date = parsedDate.date;
  final dateError = parsedDate.error;

  // Clock reading: 「下午三点半」「15:30」「9 点」「三点一刻」.
  int? hour;
  int? minute;
  String? timeError;
  final clock = RegExp(
    r'(上午|下午|晚上|中午|早上|傍晚|夜里|凌晨|深夜)?\s*'
    r'(\d{1,2}|[一二两三四五六七八九十零]{1,3})'
    r'(?:\s*[:：]\s*(\d{1,2})'
    r'|\s*点(?:\s*(半|一刻|三刻|整|[\d一二两三四五六七八九十零]{1,3})\s*分?)?)',
  ).firstMatch(cleaned);
  if (clock != null) {
    var h = _cnNumber(clock.group(2)!);
    final rawMinute = clock.group(3);
    final pointMinute = clock.group(4);
    final m = rawMinute != null
        ? int.parse(rawMinute)
        : pointMinute == '半'
        ? 30
        : pointMinute == '一刻'
        ? 15
        : pointMinute == '三刻'
        ? 45
        : pointMinute == null || pointMinute == '整'
        ? 0
        : _cnNumber(pointMinute);
    final period = clock.group(1);
    const afternoon = {'下午', '晚上', '傍晚', '夜里'};
    if (afternoon.contains(period) && h < 12) h += 12;
    if (period == '中午' && h >= 1 && h <= 5) h += 12;
    if (period == '凌晨' && h == 12) h = 0;
    if (period == '深夜' && h >= 6 && h < 12) h += 12;
    if (h < 0 || h > 23 || m < 0 || m > 59) {
      timeError = clock.group(0)!.trim();
    } else {
      hour = h;
      minute = m;
    }
  } else {
    // 3pm / 15:30 / 9am
    final english = RegExp(
      r'\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b',
    ).firstMatch(source.toLowerCase());
    if (english != null) {
      var h = int.parse(english.group(1)!);
      final m = english.group(2) == null ? 0 : int.parse(english.group(2)!);
      final suffix = english.group(3);
      if (suffix == 'pm' && h < 12) h += 12;
      if (suffix == 'am' && h == 12) h = 0;
      if (h <= 23 && m <= 59) {
        hour = h;
        minute = m;
      }
    }
  }

  // A reminder lead time is a hint, not a date.
  int? remindMinutes;
  final remind = RegExp(
    r'提醒\s*我?\s*(?:提前)?\s*(\d{1,3})\s*(分钟|小时)?',
  ).firstMatch(source);
  if (remind != null) {
    final amount = int.parse(remind.group(1)!);
    remindMinutes = amount * (remind.group(2) == '小时' ? 60 : 1);
  } else {
    final englishRemind = RegExp(
      r'\bremind(?:\s+me)?\s*(?:(\d{1,3})\s*(minutes?|mins?|hours?|hrs?)\s*before)?',
      caseSensitive: false,
    ).firstMatch(source);
    if (englishRemind != null) {
      final raw = englishRemind.group(1);
      if (raw != null) {
        final amount = int.parse(raw);
        final unit = (englishRemind.group(2) ?? '').toLowerCase();
        remindMinutes = amount * (unit.startsWith('h') ? 60 : 1);
      } else {
        // "remind me" with no lead time defaults to 15 minutes before, the
        // prototype's default.
        remindMinutes = 15;
      }
    }
  }

  if (date == null && hour == null && repeatRule == null) {
    // A reminder-only sentence keeps its intent but has no date to suggest.
    return remindMinutes == null &&
            dateError == null &&
            timeError == null &&
            repeatError == null
        ? null
        : R9NlpResult(
            remindMinutes: remindMinutes,
            dateError: dateError,
            timeError: timeError,
            repeatError: repeatError,
          );
  }

  // A time with no day means today; a repeat without a day anchors on its
  // next occurrence; a day with no time is a date-only hint.
  var dateFromRepeat = false;
  if (date == null && repeatRule != null) {
    date = _repeatAnchor(base, repeatRule);
    dateFromRepeat = true;
  }
  if (date == null && hour != null) {
    date = DateTime(base.year, base.month, base.day);
  }

  final alternatives = <R9NlpResult>[];
  if (dateError == null && timeError == null && repeatError == null) {
    for (final alternative in parsedDate.alternatives) {
      if (alternative == date) continue;
      alternatives.add(
        R9NlpResult(
          date: alternative,
          hour: hour,
          minute: minute,
          remindMinutes: remindMinutes,
          repeatRule: repeatRule,
        ),
      );
    }
  }

  return R9NlpResult(
    date: date,
    hour: hour,
    minute: minute,
    remindMinutes: remindMinutes,
    repeatRule: repeatRule,
    dateError: dateError,
    timeError: timeError,
    repeatError: repeatError,
    alternatives: alternatives,
    dateFromRepeat: dateFromRepeat,
  );
}
