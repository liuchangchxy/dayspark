import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R11 first batch: mobile calendar interaction.
///
///  * identical header search position on Today / Todo / Calendar;
///  * a text “今天” action that dims while already on today;
///  * Month / Week / Day swipe paging;
///  * the shared date picker's year / month quick select and month swipe.
void main() {
  Future<void> pumpPhone(
    WidgetTester tester, {
    String view = 'month',
  }) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: {'calendar_view_mode': view},
    );
    await tester.pumpAndSettle();
  }

  Future<void> openCalendar(WidgetTester tester) async {
    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
  }

  r9TestWidgets('mobile search action sits at the same x on all three pages', (
    tester,
  ) async {
    await pumpPhone(tester);

    final todayX = tester.getCenter(find.byTooltip('搜索')).dx;

    await tester.tap(find.text('待办').last);
    await tester.pumpAndSettle();
    final todoX = tester.getCenter(find.byTooltip('搜索')).dx;

    await openCalendar(tester);
    final calendarX = tester.getCenter(find.byTooltip('搜索')).dx;

    expect(todoX, closeTo(todayX, 0.5));
    expect(calendarX, closeTo(todayX, 0.5));
  });

  r9TestWidgets('calendar header uses text 今天 and returns to today', (
    tester,
  ) async {
    await pumpPhone(tester);
    await openCalendar(tester);

    expect(find.byIcon(Icons.today_outlined), findsNothing);
    final now = DateTime.now();
    // R13-5: on a 420px phone the header falls back to the compact date so
    // the full month never ellipsises.
    final thisMonth = '${now.year}年${now.month}月';
    expect(find.text(thisMonth), findsOneWidget);

    // Tapping 今天 while already on today is a no-op, not an error.
    await tester.tap(find.text('今天').first);
    await tester.pumpAndSettle();
    expect(find.text(thisMonth), findsOneWidget);

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    final next = DateTime(now.year, now.month + 1);
    expect(find.text('${next.year}年${next.month}月'), findsOneWidget);

    await tester.tap(find.text('今天').first);
    await tester.pumpAndSettle();
    expect(find.text(thisMonth), findsOneWidget);
  });

  r9TestWidgets('month grid swipes to the next and previous month', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'month');
    await openCalendar(tester);

    final now = DateTime.now();
    final thisMonth = '${now.year}年${now.month}月';
    final next = DateTime(now.year, now.month + 1);
    final nextMonth = '${next.year}年${next.month}月';
    expect(find.text(thisMonth), findsOneWidget);

    // Left swipe over the month grid → next month.
    await tester.dragFrom(const Offset(210, 240), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text(nextMonth), findsOneWidget);

    // Right swipe → back to this month.
    await tester.dragFrom(const Offset(210, 240), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.text(thisMonth), findsOneWidget);
  });

  r9TestWidgets('week and day views swipe to adjacent weeks and days', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'week');
    await openCalendar(tester);

    final today = DateTime.now();
    // R13-7: the phone Week view is a 7-day overview whose day groups print
    // the compact date (`12月26日`); the Day agenda keeps the spaced form.
    String md(DateTime d) => '${d.month} 月 ${d.day} 日';
    String compact(DateTime d) => '${d.month}月${d.day}日';
    expect(find.textContaining(compact(today)), findsWidgets);

    await tester.dragFrom(const Offset(210, 320), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final nextWeek = today.add(const Duration(days: 7));
    expect(find.textContaining(compact(nextWeek)), findsWidgets);
    expect(find.textContaining(compact(today)), findsNothing);

    await tester.tap(find.text('日').first);
    await tester.pumpAndSettle();
    expect(find.textContaining(md(nextWeek)), findsWidgets);

    await tester.dragFrom(const Offset(210, 420), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final nextDay = nextWeek.add(const Duration(days: 1));
    expect(find.textContaining(md(nextDay)), findsWidgets);
  });

  r9TestWidgets('browse picker opens on the year overview and picks a month', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'month');
    await openCalendar(tester);

    final now = DateTime.now();
    // R13-5: phone header uses the compact date form.
    final thisMonth = '${now.year}年${now.month}月';

    await tester.tap(find.text(thisMonth));
    await tester.pumpAndSettle();

    // One tap on the calendar title lands in the year overview: twelve mini
    // month calendars, with no extra month-name step.
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text('${now.year} 年'), findsOneWidget);
    expect(find.text('3 月').hitTestable(), findsOneWidget);
    // Already on the current year: no redundant 回到今天 action.
    expect(find.byTooltip('今天'), findsNothing);

    // Swipe the year overview left → next year; the header updates.
    await tester.drag(
      find.descendant(of: find.byType(Dialog), matching: find.byType(PageView)),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    final targetYear = now.year + 1;
    expect(find.text('$targetYear 年'), findsOneWidget);
    expect(find.byTooltip('今天'), findsOneWidget);

    // Tap a mini month → its day grid.
    await tester.tap(find.text('3 月').hitTestable());
    await tester.pumpAndSettle();
    final march = '$targetYear 年 3 月';
    expect(find.text(march), findsWidgets);

    // Swipe the day grid left → April.
    await tester.drag(
      find.descendant(of: find.byType(Dialog), matching: find.byType(PageView)),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    final april = '$targetYear 年 4 月';
    expect(find.text(april), findsWidgets);

    // Pick a day: the picker closes and the calendar browses April.
    await tester.tap(find.text('15').hitTestable().last);
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsNothing);
    expect(find.text('$targetYear年4月'), findsOneWidget);
  });

  r9TestWidgets('browse picker back closes from the root and steps from days', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'month');
    await openCalendar(tester);

    final now = DateTime.now();
    // R13-5: the phone header uses the compact date form; the picker's own
    // month title keeps the spaced form (`2026 年 12 月`).
    final thisMonth = '${now.year}年${now.month}月';
    final pickerMonth = '${now.year} 年 ${now.month} 月';
    final thisMonthShort = '${now.month} 月';

    await tester.tap(find.text(thisMonth));
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text('${now.year} 年'), findsOneWidget);

    // The year overview is the root of the browse picker: system back closes.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsNothing);

    // Reopen, pick a month, then open the year overview from the day grid.
    await tester.tap(find.text(thisMonth));
    await tester.pumpAndSettle();
    await tester.tap(find.text(thisMonthShort).hitTestable());
    await tester.pumpAndSettle();
    expect(find.text(pickerMonth), findsWidgets);

    await tester.tap(find.text(pickerMonth).last);
    await tester.pumpAndSettle();
    expect(find.text('${now.year} 年'), findsOneWidget);

    // Back from a non-root year overview returns to the day grid.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text(pickerMonth), findsWidgets);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsNothing);
  });

  r9TestWidgets('year overview rows grow with the extra-large text scale', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: {'calendar_view_mode': 'month', 'text_scale': 'xlarge'},
    );
    await tester.pumpAndSettle();
    await openCalendar(tester);

    final now = DateTime.now();
    await tester.tap(find.text('${now.year}年${now.month}月'));
    await tester.pumpAndSettle();
    expect(find.text('${now.year} 年'), findsOneWidget);

    // At 1.25 each row is 11 * 1.25 + 2 = 15.75 -> 18 (rounded), the title
    // 25, so the mini month is 6 * 18 + 25 = 133, up from the 128 standard.
    final heights = tester
        .widgetList<SizedBox>(
          find.ancestor(
            of: find.text('3 月').hitTestable(),
            matching: find.byType(SizedBox),
          ),
        )
        .map((box) => box.height ?? 0)
        .where((h) => h >= 130);
    expect(heights, isNotEmpty, reason: 'mini month must grow past 128');

    // Two digits must stay on one line: the mini cell is only ~13dp wide, so
    // an unconstrained Text wraps "29" into "2" + "9" and the clipped second
    // line looked like an extra row of numbers. Every date is laid out on a
    // single line and scaled down to fit its cell.
    final dates = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('year-overview-pager')),
            matching: find.byType(Text),
          ),
        )
        .where((text) => RegExp(r'^\d{1,2}$').hasMatch(text.data ?? ''));
    expect(dates, isNotEmpty);
    for (final text in dates) {
      expect(text.maxLines, 1, reason: '${text.data} wrapped in its cell');
    }
  });
}
