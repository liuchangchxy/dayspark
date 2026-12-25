import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  r9TestWidgets('probe mobile header widths', (tester) async {
    tester.view.physicalSize = const Size(420, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: const {'calendar_view_mode': 'month'},
    );
    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);

    for (final label in ['今天', '2026年12月', '2026 年 12 月']) {
      for (final e in find.text(label).evaluate()) {
        final box = e.renderObject as RenderBox?;
        final pos = box?.localToGlobal(Offset.zero);
        debugPrint('TEXT [$label] pos=$pos size=${box?.size}');
      }
    }
  });
}
