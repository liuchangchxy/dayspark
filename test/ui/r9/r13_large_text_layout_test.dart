import 'package:dayspark/data/local/database/app_database.dart'
    show AppDatabase, TagsCompanion, TodoTagsCompanion;
import 'package:dayspark/l10n/r9_editor_strings.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/today_page.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-4 P2-5 / P1-9: extra-large text and a 1600px desktop must keep titles
/// readable, meta short and every surface free of RenderFlex overflows.
void main() {
  final fixedNow = DateTime(2026, 10, 5, 9, 30);

  Future<AppDatabase> pumpLarge(
    WidgetTester tester, {
    required Locale locale,
    required Size size,
    Map<String, String> initialQuery = const {},
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    return pumpR9App(
      tester,
      locale: locale,
      desktop: size.width >= 1000,
      preferences: const {'text_scale': 'xlarge'},
      initialQuery: initialQuery,
      overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
    );
  }

  Future<void> seedAgentTodo(
    AppDatabase db, {
    required String summary,
    required DateTime dueDate,
    int priority = 3,
  }) async {
    final id = await seedTodo(
      db,
      summary: summary,
      dueDate: dueDate,
      priority: priority,
    );
    final tagId = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'Agent'));
    await db
        .into(db.todoTags)
        .insert(TodoTagsCompanion.insert(todoId: id, tagId: tagId));
  }

  r9TestWidgets('1600px extra-large Today shows the full left-column title', (
    tester,
  ) async {
    final db = await pumpLarge(
      tester,
      locale: const Locale('en'),
      size: const Size(1600, 900),
    );
    await seedAgentTodo(
      db,
      summary: 'R13 overdue review item with a long readable title',
      dueDate: DateTime(2026, 10, 4),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TodayPage), findsOneWidget);
    final row = find.byType(R9TodoRow).first;
    expect(row, findsOneWidget);
    final title = find.text('R13 overdue review item with a long readable title');
    expect(title, findsOneWidget);
    final rect = tester.getRect(title);
    expect(rect.width, greaterThan(140));
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('priority plus Agent badge coexist without RenderFlex overflow', (
    tester,
  ) async {
    final db = await pumpLarge(
      tester,
      locale: const Locale('en'),
      size: const Size(390, 844),
    );
    await seedAgentTodo(
      db,
      summary: 'Finish the R13 large-text layout and verify every row',
      dueDate: DateTime(2026, 10, 5),
    );
    await tester.pumpAndSettle();

    // The priority label and Agent badge are both present on the seeded row.
    expect(find.text('High'), findsWidgets);
    expect(find.text('Agent'), findsWidgets);
    expect(
      find.text('Finish the R13 large-text layout and verify every row'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('subtask meta uses the short bilingual wording', (tester) async {
    final en = R9EditorStrings.language('en');
    expect(en.subtaskMeta('Personal'), 'Inherits · Personal');
    expect(
      en.subtaskMetaRepeating('Daily', 'Personal'),
      'Inherits · Personal · Daily',
    );
    final zh = R9EditorStrings.language('zh');
    expect(zh.subtaskMeta('日常'), '继承 · 日常');
    expect(zh.subtaskMetaRepeating('每天', '日常'), '继承 · 日常 · 每天');
  });

  r9TestWidgets('English extra-large desktop fits seven accents on one row', (
    tester,
  ) async {
    await pumpLarge(
      tester,
      locale: const Locale('en'),
      size: const Size(1440, 960),
      initialQuery: const {'open': 'settings', 'section': 'appearance'},
    );

    final wrap = find.byWidgetPredicate(
      (w) => w is Wrap && w.children.length == 7 && w.spacing == 7,
    );
    expect(wrap, findsOneWidget);
    final ys = [
      for (final child in tester.widget<Wrap>(wrap).children)
        tester.getCenter(find.byWidget(child)).dy,
    ];
    for (final y in ys) {
      expect((y - ys.first).abs(), lessThan(2));
    }
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('AI page has no overflow at extra-large text', (tester) async {
    await pumpLarge(
      tester,
      locale: const Locale('en'),
      size: const Size(390, 844),
      initialQuery: const {'open': 'ai'},
    );

    expect(find.byType(R9AiPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
