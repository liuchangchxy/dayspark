import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/reminders_provider.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

void main() {
  const mobileSize = Size(402, 874);
  final fixedNow = DateTime(2026, 12, 29, 22, 29, 0);
  final future = DateTime(2026, 12, 29, 22, 30, 0);

  void useMobileViewport(WidgetTester tester) {
    tester.view.physicalSize = mobileSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<int> seedEvent(
    AppDatabase db, {
    required String summary,
    required DateTime startDt,
    required DateTime endDt,
  }) async {
    final calId = (await db.select(db.calendars).get()).first.id;
    return db
        .into(db.events)
        .insert(
          EventsCompanion.insert(
            calendarId: calId,
            summary: summary,
            startDt: startDt,
            endDt: endDt,
            isAllDay: const Value(false),
          ),
        );
  }

  void expectSnackBarInsideSheet(
    WidgetTester tester,
    String expectedMessage,
  ) {
    final sheetFinder = find.byType(BottomSheet);
    expect(sheetFinder, findsOneWidget);

    final sheetMessenger = find.descendant(
      of: sheetFinder,
      matching: find.byType(ScaffoldMessenger),
    );
    expect(sheetMessenger, findsOneWidget);

    final snackFinder = find.byType(SnackBar);
    expect(snackFinder, findsOneWidget);
    expect(
      find.descendant(of: sheetMessenger, matching: snackFinder),
      findsOneWidget,
    );

    final msgFinder = find.text(expectedMessage);
    expect(msgFinder, findsOneWidget);
    expect(
      find.descendant(of: snackFinder, matching: msgFinder),
      findsOneWidget,
    );

    final screenRect = Offset.zero & mobileSize;
    final sheetRect = tester.getRect(sheetFinder);
    final snackRect = tester.getRect(snackFinder);
    final msgRect = tester.getRect(msgFinder);
    final saveRect = tester.getRect(find.text('保存'));

    expect(msgRect.left, greaterThanOrEqualTo(sheetRect.left));
    expect(msgRect.top, greaterThanOrEqualTo(sheetRect.top));
    expect(msgRect.right, lessThanOrEqualTo(sheetRect.right));
    expect(msgRect.bottom, lessThanOrEqualTo(sheetRect.bottom));
    expect(snackRect.left, greaterThanOrEqualTo(screenRect.left));
    expect(snackRect.top, greaterThanOrEqualTo(screenRect.top));
    expect(snackRect.right, lessThanOrEqualTo(screenRect.right));
    expect(snackRect.bottom, lessThanOrEqualTo(screenRect.bottom));
    // Keep Cancel/Save tappable below the in-sheet SnackBar.
    expect(snackRect.bottom, lessThanOrEqualTo(saveRect.top));
  }

  r9TestWidgets(
    'mobile todo editor sheet shows empty-title snackbar inside the sheet',
    (tester) async {
      useMobileViewport(tester);
      final db = await pumpR9App(tester);
      final todoId = await seedTodo(db, summary: '测试待办', dueDate: future);
      await updateR9Query(tester, db, {'open': 'todo', 'id': '$todoId'});

      await tester.tap(find.byTooltip('更多动作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '   ');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expectSnackBarInsideSheet(tester, '标题不能为空');
    },
  );

  r9TestWidgets(
    'mobile todo editor sheet shows past-reminder snackbar inside the sheet',
    (tester) async {
      useMobileViewport(tester);
      final overrides = [reminderNowProvider.overrideWithValue(() => fixedNow)];
      final db = await pumpR9App(tester, overrides: overrides);
      final todoId = await seedTodo(
        db,
        summary: '提醒待办',
        dueDate: future,
        dueHasTime: true,
      );
      await updateR9Query(
        tester,
        db,
        {'open': 'todo', 'id': '$todoId'},
        overrides: overrides,
      );

      await tester.tap(find.byTooltip('更多动作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('还没有提醒，点此添加。').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('提前 5 分钟'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expectSnackBarInsideSheet(tester, '提醒时间已过，请选择未来时间或移除提醒');
    },
  );

  r9TestWidgets(
    'mobile event editor sheet shows empty-title snackbar inside the sheet',
    (tester) async {
      useMobileViewport(tester);
      final db = await pumpR9App(tester);
      final eventId = await seedEvent(
        db,
        summary: '测试日程',
        startDt: fixedNow,
        endDt: future.add(const Duration(hours: 1)),
      );
      await updateR9Query(tester, db, {'open': 'event', 'id': '$eventId'});

      await tester.tap(find.byTooltip('更多动作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更多字段').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expectSnackBarInsideSheet(tester, '标题不能为空');
    },
  );

  r9TestWidgets(
    'mobile event editor sheet shows past-reminder snackbar inside the sheet',
    (tester) async {
      useMobileViewport(tester);
      final overrides = [reminderNowProvider.overrideWithValue(() => fixedNow)];
      final db = await pumpR9App(tester, overrides: overrides);
      final eventId = await seedEvent(
        db,
        summary: '提醒日程',
        startDt: fixedNow,
        endDt: future.add(const Duration(hours: 1)),
      );
      await updateR9Query(
        tester,
        db,
        {'open': 'event', 'id': '$eventId'},
        overrides: overrides,
      );

      await tester.tap(find.byTooltip('更多动作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('更多字段').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('还没有提醒，点此添加。').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('准时'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expectSnackBarInsideSheet(tester, '提醒时间已过，请选择未来时间或移除提醒');
    },
  );
}
