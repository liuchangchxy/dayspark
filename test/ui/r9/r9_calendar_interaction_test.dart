import 'package:dayspark/ui/r9/primitives.dart';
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
    final thisMonth = '${now.year} 年 ${now.month} 月';
    expect(find.text(thisMonth), findsOneWidget);

    // Tapping 今天 while already on today is a no-op, not an error.
    await tester.tap(find.text('今天').first);
    await tester.pumpAndSettle();
    expect(find.text(thisMonth), findsOneWidget);

    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    final next = DateTime(now.year, now.month + 1);
    expect(find.text('${next.year} 年 ${next.month} 月'), findsOneWidget);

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
    final thisMonth = '${now.year} 年 ${now.month} 月';
    final next = DateTime(now.year, now.month + 1);
    final nextMonth = '${next.year} 年 ${next.month} 月';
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
    String md(DateTime d) => '${d.month} 月 ${d.day} 日';
    expect(find.textContaining(md(today)), findsWidgets);

    await tester.dragFrom(const Offset(210, 320), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final nextWeek = today.add(const Duration(days: 7));
    expect(find.textContaining(md(nextWeek)), findsWidgets);
    expect(find.textContaining(md(today)), findsNothing);

    await tester.tap(find.text('日').first);
    await tester.pumpAndSettle();
    expect(find.textContaining(md(nextWeek)), findsWidgets);

    await tester.dragFrom(const Offset(210, 420), const Offset(-300, 0));
    await tester.pumpAndSettle();
    final nextDay = nextWeek.add(const Duration(days: 1));
    expect(find.textContaining(md(nextDay)), findsWidgets);
  });

  r9TestWidgets('date picker selects year and month and swipes months', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'month');
    await openCalendar(tester);

    final now = DateTime.now();
    final first = now.year - (now.year % 12);
    final thisMonth = '${now.year} 年 ${now.month} 月';

    await tester.tap(find.text(thisMonth));
    await tester.pumpAndSettle();

    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text('远跳'), findsNothing);
    expect(find.text('今天'), findsWidgets);

    // Month title → year page (12 years per page).
    await tester.tap(find.text(thisMonth).last);
    await tester.pumpAndSettle();
    expect(find.text('$first – ${first + 11}'), findsOneWidget);

    // Pick next year → month grid.
    final targetYear = now.year + 1;
    await tester.tap(find.text('$targetYear'));
    await tester.pumpAndSettle();
    expect(find.text('$targetYear 年'), findsOneWidget);

    // Pick March → back to the month calendar.
    await tester.tap(find.text('3 月'));
    await tester.pumpAndSettle();
    final march = '$targetYear 年 3 月';
    expect(find.text(march), findsWidgets);

    // Swipe the picker grid left → April.
    await tester.drag(
      find.byType(R9HorizontalSwipe).last,
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    final april = '$targetYear 年 4 月';
    expect(find.text(april), findsWidgets);

    // Pick a day: the picker closes and the calendar browses April.
    await tester.tap(find.text('15').last);
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsNothing);
    expect(find.text(april), findsOneWidget);
  });

  r9TestWidgets('date picker back steps month → years → calendar', (
    tester,
  ) async {
    await pumpPhone(tester, view: 'month');
    await openCalendar(tester);

    final now = DateTime.now();
    final first = now.year - (now.year % 12);
    final thisMonth = '${now.year} 年 ${now.month} 月';
    final range = '$first – ${first + 11}';

    await tester.tap(find.text(thisMonth));
    await tester.pumpAndSettle();
    await tester.tap(find.text(thisMonth).last);
    await tester.pumpAndSettle();
    expect(find.text(range), findsOneWidget);
    await tester.tap(find.text('${now.year}'));
    await tester.pumpAndSettle();
    expect(find.text('${now.year} 年'), findsOneWidget);

    // System back steps back one level at a time, not out of the picker.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text(range), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsOneWidget);
    expect(find.text(thisMonth), findsWidgets);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('选择日期'), findsNothing);
  });
}
