import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/domain/providers/theme_provider.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/ui/r9/pages/calendar_page.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/pages/todo_page.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/shell.dart';

/// Native UI flows for the R9.1 shell. These run the shipped shell, the real
/// provider graph and a real Drift database inside the native harness, so a
/// regression in wiring (not just in a widget's paint) fails CI.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'app_locale': 'zh',
      'theme_mode': 'light',
      'calendar_view_mode': 'week',
    });
    FlutterSecureStorage.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db
        .into(db.calendars)
        .insert(
          CalendarsCompanion.insert(
            name: 'Personal',
            color: const Value('#5F7183'),
            isDefault: const Value(true),
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> launch(
    WidgetTester tester, {
    Size size = const Size(1280, 900),
    Map<String, String> initialQuery = const {},
    Map<String, Object> preferences = const {},
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (preferences.isNotEmpty) {
      SharedPreferences.setMockInitialValues({
        'app_locale': 'zh',
        'theme_mode': 'light',
        'calendar_view_mode': 'week',
        ...preferences,
      });
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          home: R9AppShell(initialQuery: initialQuery),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  }

  testWidgets('shell switches between Today, To-dos and Calendar', (
    tester,
  ) async {
    await launch(tester);
    expect(find.byType(R9AppShell), findsOneWidget);

    await tester.tap(find.text('待办').last);
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);

    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);

    await dispose(tester);
  });

  testWidgets('composer writes a real to-do and the Today list shows it', (
    tester,
  ) async {
    await launch(tester);

    // `composer.js` / R9.1 `.cbar`: the bar reads 记一件事……, not the old
    // "添加待办或日程" placeholder.
    await tester.tap(find.text('记一件事……'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '买牛奶');
    await tester.tap(find.text('创建待办').last);
    await tester.pumpAndSettle();

    final rows = await db.select(db.todos).get();
    expect(rows.map((row) => row.summary), contains('买牛奶'));

    // The saved to-do is reachable from its confirmation toast.
    expect(find.text('已添加：买牛奶'), findsOneWidget);
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(find.text('买牛奶'), findsWidgets);

    await dispose(tester);
  });

  testWidgets('checking a to-do writes COMPLETED through the real writer', (
    tester,
  ) async {
    await launch(tester);
    final id = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: (await db.select(db.calendars).get()).first.id,
            summary: '给花浇水',
            dueDate: Value(DateTime.now()),
          ),
        );
    await tester.pumpAndSettle();

    final check = find.byWidgetPredicate(
      (widget) => widget is R9Check && widget.semanticLabel == '完成 给花浇水',
    );
    expect(check, findsOneWidget);
    await tester.tap(check);
    await tester.pumpAndSettle();

    final row = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(row.status, 'COMPLETED');

    // The confirmation is actionable and bounded: its Undo is the only path
    // back to the pre-completion state.
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    final reopened = await (db.select(
      db.todos,
    )..where((t) => t.id.equals(id))).getSingle();
    expect(reopened.status, 'NEEDS-ACTION');
    expect(reopened.completedAt, isNull);

    await dispose(tester);
  });

  testWidgets('search finds a saved to-do through the real query path', (
    tester,
  ) async {
    await launch(tester);
    final calendarId = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '买牛奶',
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '牛奶');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.textContaining('买牛奶'), findsWidgets);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TodayPage), findsOneWidget);

    await dispose(tester);
  });

  testWidgets('theme style selection persists through the real settings UI', (
    tester,
  ) async {
    await launch(tester);

    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观').last);
    await tester.pumpAndSettle();
    expect(find.text('主题风格'), findsOneWidget);

    await tester.tap(find.text('雾蓝'));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme_style'), 'mist');
    expect(prefs.getString('theme_color'), 'blue');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(R9AppShell)),
    );
    expect(container.read(themeStyleProvider), AppThemeStyle.mist);
    expect(container.read(themeColorProvider), AppAccent.blue);

    await tester.tap(find.text('深色模式'));
    await tester.pumpAndSettle();
    expect(prefs.getString('theme_mode'), 'dark');
    expect(container.read(themeModeProvider), ThemeMode.dark);

    await dispose(tester);
  });

  testWidgets('system back returns to Today after an in-page jump', (
    tester,
  ) async {
    await launch(tester);
    final calendarId = (await db.select(db.calendars).get()).first.id;
    await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: '未安排的事',
          ),
        );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('未安排待办'));
    await tester.pumpAndSettle();
    expect(find.byType(TodoPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(TodayPage), findsOneWidget);

    await dispose(tester);
  });

  testWidgets('mobile calendar swipes between months', (tester) async {
    await launch(
      tester,
      size: const Size(420, 860),
      preferences: {'calendar_view_mode': 'month'},
    );

    await tester.tap(find.text('日历').last);
    await tester.pumpAndSettle();
    expect(find.byType(CalendarPage), findsOneWidget);

    final now = DateTime.now();
    final next = DateTime(now.year, now.month + 1);
    final nextTitle = '${next.year} 年 ${next.month} 月';
    expect(find.text('${now.year} 年 ${now.month} 月'), findsOneWidget);

    await tester.dragFrom(const Offset(210, 240), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text(nextTitle), findsOneWidget);

    await dispose(tester);
  });

  testWidgets('mobile dock reorders by long press and persists', (
    tester,
  ) async {
    await launch(tester, size: const Size(420, 860));
    final todoDock = find.byKey(const ValueKey('r9-dock-todo'));
    final calendarDock = find.byKey(const ValueKey('r9-dock-calendar'));
    expect(
      tester.getCenter(todoDock).dx,
      lessThan(tester.getCenter(calendarDock).dx),
    );

    final start = tester.getCenter(todoDock);
    final distance = tester.getCenter(calendarDock).dx - start.dx;
    final gesture = await tester.startGesture(start);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 100));
    for (var i = 1; i <= 8; i++) {
      await gesture.moveBy(Offset(distance / 8, 0));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('r9_workspace_dock_order'), 'today,calendar,todo,me');
    expect(
      tester.getCenter(find.byKey(const ValueKey('r9-dock-calendar'))).dx,
      lessThan(tester.getCenter(find.byKey(const ValueKey('r9-dock-todo'))).dx),
    );

    await dispose(tester);
  });
}
