import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/domain/utils/r9_nlp.dart';

/// Table-driven contract for `parseR9Nlp` (benchmark P2-5).
///
/// One fixed base day (Wednesday 2026-12-16) keeps every expectation
/// deterministic; the parser never reads the system clock. The parser is a
/// pure function: the static guard below proves it has no storage import.
void main() {
  final base = DateTime(2026, 12, 16);

  R9NlpResult parse(String text, {bool forEvent = false}) =>
      parseR9Nlp(text, base: base, forEvent: forEvent)!;

  group('relative dates', () {
    final cases = <(String, DateTime)>[
      ('今天交周报', DateTime(2026, 12, 16)),
      ('今日完成', DateTime(2026, 12, 16)),
      ('明天交周报', DateTime(2026, 12, 17)),
      ('明日复诊', DateTime(2026, 12, 17)),
      ('后天开会', DateTime(2026, 12, 18)),
      ('大后天出发', DateTime(2026, 12, 19)),
      ('3天后回访', DateTime(2026, 12, 19)),
      ('三天后回访', DateTime(2026, 12, 19)),
      ('10天后付款', DateTime(2026, 12, 26)),
      ('两周后复盘', DateTime(2026, 12, 30)),
      ('2周后复盘', DateTime(2026, 12, 30)),
      ('1个月后体检', DateTime(2027, 1, 16)),
      ('两个月后体检', DateTime(2027, 2, 16)),
      ('下周提交', DateTime(2026, 12, 21)),
      ('下下周提交', DateTime(2026, 12, 28)),
      ('下周一开会', DateTime(2026, 12, 21)),
      ('下周三交报告', DateTime(2026, 12, 23)),
      ('下下周一交报告', DateTime(2026, 12, 28)),
      ('周五下午写论文', DateTime(2026, 12, 18)),
      ('周日休息', DateTime(2026, 12, 20)),
      ('周末大扫除', DateTime(2026, 12, 19)),
      ('下周末大扫除', DateTime(2026, 12, 26)),
      ('下个月续费', DateTime(2027, 1, 16)),
      ('下个月5号续费', DateTime(2027, 1, 5)),
      ('本月20号交租', DateTime(2026, 12, 20)),
      ('月底结算', DateTime(2026, 12, 31)),
      ('下个月底结算', DateTime(2027, 1, 31)),
      ('年底盘点', DateTime(2026, 12, 31)),
      ('年末盘点', DateTime(2026, 12, 31)),
      ('20号交租', DateTime(2026, 12, 20)),
      ('5号交租', DateTime(2027, 1, 5)),
    ];
    for (final (text, expected) in cases) {
      test('「$text」 → ${expected.year}-${expected.month}-${expected.day}', () {
        final result = parse(text);
        expect(result.date, expected);
        expect(result.dateError, isNull);
        expect(result.isUsable, isTrue);
      });
    }
  });

  group('absolute dates', () {
    final cases = <(String, DateTime)>[
      ('2026年12月20日交稿', DateTime(2026, 12, 20)),
      ('2026年12月20号交稿', DateTime(2026, 12, 20)),
      ('2027年1月5日续费', DateTime(2027, 1, 5)),
      ('2026/12/20交稿', DateTime(2026, 12, 20)),
      ('2027/1/5续费', DateTime(2027, 1, 5)),
      ('2026-12-20交稿', DateTime(2026, 12, 20)),
      ('12月20日交稿', DateTime(2026, 12, 20)),
      ('1月5日续费', DateTime(2027, 1, 5)),
      ('12/20交稿', DateTime(2026, 12, 20)),
      ('12/31跨年', DateTime(2026, 12, 31)),
    ];
    for (final (text, expected) in cases) {
      test('「$text」 → ${expected.year}-${expected.month}-${expected.day}', () {
        final result = parse(text);
        expect(result.date, expected);
        expect(result.dateError, isNull);
      });
    }

    test('3/4 offers the swapped day-first reading as a candidate', () {
      final result = parse('3/4交稿');
      expect(result.date, DateTime(2027, 3, 4));
      expect(result.alternatives.single.date, DateTime(2027, 4, 3));
      expect(result.isUsable, isTrue);
    });

    test('12/20 has no swapped candidate because month 20 does not exist', () {
      final result = parse('12/20交稿');
      expect(result.date, DateTime(2026, 12, 20));
      expect(result.alternatives, isEmpty);
    });

    test('a weekday that is today offers next week as an alternative', () {
      // 2026-12-16 is a Wednesday.
      final result = parse('周三交报告');
      expect(result.date, DateTime(2026, 12, 16));
      expect(result.alternatives.single.date, DateTime(2026, 12, 23));
    });

    test('a non-today weekday has no alternative', () {
      final result = parse('周五交报告');
      expect(result.date, DateTime(2026, 12, 18));
      expect(result.alternatives, isEmpty);
    });

    test('weekend on a Sunday offers today and next Saturday', () {
      final sunday = parseR9Nlp('周末打扫', base: DateTime(2026, 12, 20))!;
      expect(sunday.date, DateTime(2026, 12, 20));
      expect(sunday.alternatives.single.date, DateTime(2026, 12, 26));
    });

    test('alternatives carry the same clock and repeat as the primary', () {
      final result = parse('3/4下午三点复盘');
      expect(result.hour, 15);
      expect(result.alternatives.single.hour, 15);
      expect(result.alternatives.single.minute, 0);
    });
  });

  group('invalid dates are reported, never clamped', () {
    final cases = <String>[
      '2月30日交稿',
      '2026年2月29日交稿',
      '2026年13月1日交稿',
      '2026年12月32日交稿',
      '0天后回访',
      '1/32交稿',
      '0日交租',
      '下下个月30号续费',
    ];
    for (final text in cases) {
      test('「$text」 reports a date error', () {
        final result = parse(text);
        expect(result.dateError, isNotNull, reason: text);
        expect(result.isUsable, isFalse, reason: text);
        expect(result.date, isNull, reason: text);
      });
    }

    test('a real leap day is accepted', () {
      expect(parse('2024年2月29日体检').date, DateTime(2024, 2, 29));
    });
  });

  group('clock readings', () {
    final cases = <(String, int, int)>[
      ('下午三点开会', 15, 0),
      ('下午三点半开会', 15, 30),
      ('下午3点开会', 15, 0),
      ('下午3:30开会', 15, 30),
      ('晚上八点一刻开会', 20, 15),
      ('上午十点三刻开会', 10, 45),
      ('上午十点零五分开会', 10, 5),
      ('十点二十分开会', 10, 20),
      ('九点整开会', 9, 0),
      ('9点开会', 9, 0),
      ('9:30开会', 9, 30),
      ('21:45复盘', 21, 45),
      ('中午12点吃饭', 12, 0),
      ('中午1点吃饭', 13, 0),
      ('凌晨12点值班', 0, 0),
      ('深夜11点值班', 23, 0),
      ('下午三点二十开会', 15, 20),
      ('晚上七点五十开会', 19, 50),
    ];
    for (final (text, hour, minute) in cases) {
      test('「$text」 → $hour:$minute', () {
        final result = parse(text);
        expect(result.hour, hour);
        expect(result.minute, minute);
        expect(result.timeError, isNull);
      });
    }

    test('a bare clock defaults its date to today', () {
      final result = parse('下午三点开会');
      expect(result.date, DateTime(2026, 12, 16));
    });

    test('明早 expands to tomorrow morning', () {
      final result = parse('明早8点跑步');
      expect(result.date, DateTime(2026, 12, 17));
      expect(result.hour, 8);
      expect(result.minute, 0);
    });

    test('今晚 expands to tonight', () {
      final result = parse('今晚9点复盘');
      expect(result.date, DateTime(2026, 12, 16));
      expect(result.hour, 21);
    });

    test('明晚 expands to tomorrow evening', () {
      final result = parse('明晚7点半聚餐');
      expect(result.date, DateTime(2026, 12, 17));
      expect(result.hour, 19);
      expect(result.minute, 30);
    });

    final invalid = <String>['25点开会', '明天25:00开会', '下午25点开会'];
    for (final text in invalid) {
      test('「$text」 reports a time error', () {
        final result = parse(text);
        expect(result.timeError, isNotNull, reason: text);
        expect(result.isUsable, isFalse, reason: text);
        expect(result.hour, isNull, reason: text);
      });
    }

    test('english clocks keep working', () {
      expect(parse('Standup at 3pm').hour, 15);
      expect(parse('Standup at 12am').hour, 0);
      expect(parse('Standup at 12pm').hour, 12);
    });
  });

  group('repeat words map to a bare RRULE', () {
    final cases = <(String, String, DateTime)>[
      ('每天喝水', 'FREQ=DAILY', DateTime(2026, 12, 16)),
      ('天天喝水', 'FREQ=DAILY', DateTime(2026, 12, 16)),
      ('每天', 'FREQ=DAILY', DateTime(2026, 12, 16)),
      ('每2天浇水', 'FREQ=DAILY;INTERVAL=2', DateTime(2026, 12, 16)),
      ('每隔3天浇水', 'FREQ=DAILY;INTERVAL=3', DateTime(2026, 12, 16)),
      ('每周复盘', 'FREQ=WEEKLY', DateTime(2026, 12, 16)),
      ('每两周复盘', 'FREQ=WEEKLY;INTERVAL=2', DateTime(2026, 12, 16)),
      ('每周一例会', 'FREQ=WEEKLY;BYDAY=MO', DateTime(2026, 12, 21)),
      ('每周三复盘', 'FREQ=WEEKLY;BYDAY=WE', DateTime(2026, 12, 16)),
      ('每周五复盘', 'FREQ=WEEKLY;BYDAY=FR', DateTime(2026, 12, 18)),
      ('每周日休息', 'FREQ=WEEKLY;BYDAY=SU', DateTime(2026, 12, 20)),
      ('每周一到周五上班', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
          DateTime(2026, 12, 16)),
      ('工作日打卡', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR', DateTime(2026, 12, 16)),
      ('每个工作日打卡', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
          DateTime(2026, 12, 16)),
      ('法定工作日打卡', 'FREQ=DAILY;X-DS-KIND=STATUTORY_WORKDAY',
          DateTime(2026, 12, 16)),
      ('每月5号交房租', 'FREQ=MONTHLY;BYMONTHDAY=5', DateTime(2027, 1, 5)),
      ('每月20号交房租', 'FREQ=MONTHLY;BYMONTHDAY=20', DateTime(2026, 12, 20)),
      ('每月最后一天结算', 'FREQ=MONTHLY;BYMONTHDAY=-1',
          DateTime(2026, 12, 31)),
      ('每月底结算', 'FREQ=MONTHLY;BYMONTHDAY=-1', DateTime(2026, 12, 31)),
      ('每月对账', 'FREQ=MONTHLY', DateTime(2026, 12, 16)),
      ('每年体检', 'FREQ=YEARLY', DateTime(2026, 12, 16)),
      ('every day stretch', 'FREQ=DAILY', DateTime(2026, 12, 16)),
      ('daily standup', 'FREQ=DAILY', DateTime(2026, 12, 16)),
      ('weekly review', 'FREQ=WEEKLY', DateTime(2026, 12, 16)),
      ('every Monday standup', 'FREQ=WEEKLY;BYDAY=MO',
          DateTime(2026, 12, 21)),
      ('weekdays standup', 'FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR',
          DateTime(2026, 12, 16)),
    ];
    for (final (text, rule, anchor) in cases) {
      test('「$text」 → $rule', () {
        final result = parse(text);
        expect(result.repeatRule, rule);
        expect(result.repeatError, isNull);
        expect(result.date, anchor);
      });
    }

    test('a repeat without a day marks its date as derived', () {
      final result = parse('每天喝水');
      expect(result.dateFromRepeat, isTrue);
      expect(result.isUsable, isTrue);
    });

    test('a named day beside a repeat is not derived', () {
      final result = parse('明天开始每天喝水');
      expect(result.date, DateTime(2026, 12, 17));
      expect(result.dateFromRepeat, isFalse);
      expect(result.repeatRule, 'FREQ=DAILY');
    });

    test('a repeat word is not also read as a one-off date', () {
      final result = parse('每周一例会');
      expect(result.repeatRule, 'FREQ=WEEKLY;BYDAY=MO');
      expect(result.date, DateTime(2026, 12, 21));
      expect(result.alternatives, isEmpty);
    });

    test('repeat and clock combine', () {
      final result = parse('每周一上午十点例会');
      expect(result.repeatRule, 'FREQ=WEEKLY;BYDAY=MO');
      expect(result.date, DateTime(2026, 12, 21));
      expect(result.hour, 10);
      expect(result.minute, 0);
    });

    test('monthly repeat and clock combine', () {
      final result = parse('每月5号下午3点交报告');
      expect(result.repeatRule, 'FREQ=MONTHLY;BYMONTHDAY=5');
      expect(result.date, DateTime(2027, 1, 5));
      expect(result.hour, 15);
    });

    test('yearly repeat keeps an explicit month-day', () {
      final result = parse('每年1月1日总结');
      expect(result.repeatRule, 'FREQ=YEARLY');
      expect(result.date, DateTime(2027, 1, 1));
    });

    final invalid = <String>['每月32号交租', '每0天浇水', '每1001天浇水'];
    for (final text in invalid) {
      test('「$text」 reports a repeat error', () {
        final result = parse(text);
        expect(result.repeatError, isNotNull, reason: text);
        expect(result.isUsable, isFalse, reason: text);
        expect(result.repeatRule, isNull, reason: text);
      });
    }
  });

  group('reminders, empty input and phrase stripping', () {
    test('a reminder keeps its lead time', () {
      final result = parse('明天下午三点写论文，提醒我提前15分钟');
      expect(result.date, DateTime(2026, 12, 17));
      expect(result.hour, 15);
      expect(result.remindMinutes, 15);
    });

    test('a reminder-only sentence returns its lead time', () {
      final result = parse('提醒我提前10分钟');
      expect(result.remindMinutes, 10);
      expect(result.date, isNull);
      expect(result.isUsable, isFalse);
    });

    test('an unrelated sentence parses to null', () {
      expect(parseR9Nlp('   ', base: base), isNull);
      expect(parseR9Nlp('买牛奶', base: base), isNull);
    });

    test('date phrase stripping never eats a repeat word', () {
      expect(r9DatePhrase.hasMatch('每周一例会'), isFalse);
      expect(r9RepeatPhrase.hasMatch('每周一例会'), isTrue);
      expect(r9RepeatPhrase.hasMatch('每月5号交租'), isTrue);
      expect(r9DatePhrase.hasMatch('下个月底结算'), isTrue);
    });

    test('the parser has no storage dependency and never writes', () {
      final source = File('lib/domain/utils/r9_nlp.dart').readAsStringSync();
      expect(source.contains('app_database'), isFalse);
      expect(source.contains('package:drift'), isFalse);
      expect(source.contains('flutter_riverpod'), isFalse);
      expect(source.contains('.insert('), isFalse);
      expect(source.contains('.update('), isFalse);
      expect(source.contains('.delete('), isFalse);
    });
  });
}
