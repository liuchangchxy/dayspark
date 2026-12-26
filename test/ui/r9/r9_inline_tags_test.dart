import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/ui/r9/inline_tags.dart';

import '../../support/r9_harness.dart';

void main() {
  test('parses inline tags and cleans the title', () {
    final parsed = parseR9InlineTags('给王总 #工作 #urgent 汇报 #工作');
    expect(parsed.cleanTitle, '给王总 汇报');
    expect(parsed.names, ['工作', 'urgent']);
  });

  test('trailing query is the unfinished #token at the end', () {
    expect(r9InlineTagQuery('买牛奶 #工'), '工');
    expect(r9InlineTagQuery('#'), '');
    expect(r9InlineTagQuery('C# 学习'), isNull);
    expect(r9InlineTagQuery('买牛奶 #工作 '), isNull);
  });

  test('completion replaces the partial token and keeps the rest', () {
    expect(r9CompleteInlineTag('买牛奶 #工', '工作'), '买牛奶 #工作 ');
    expect(r9CompleteInlineTag('买牛奶 #工', null), '买牛奶 ');
    expect(r9CompletedInlineTags('买牛奶 #工作 两盒 #'), ['工作']);
    expect(r9RemoveInlineTag('买牛奶 #工作 两盒', '工作'), '买牛奶 两盒');
  });

  r9TestWidgets('typing # offers existing tags and creates on submit', (
    tester,
  ) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await tester.tap(find.text('Jot something down…'));
    await tester.pumpAndSettle();

    final field = find.byType(TextField).first;
    await tester.enterText(field, 'Buy milk #gro');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inline-tag-create')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('inline-tag-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('inline-tag:gro')), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, 'Buy milk #gro ');

    // Submitting maps the inline tag onto a real tag and stores the clean title.
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final todos = await db.select(db.todos).get();
    expect(todos.single.summary, 'Buy milk');
    final tags = await db.select(db.tags).get();
    expect(tags.map((t) => t.name), ['gro']);
  });
}
