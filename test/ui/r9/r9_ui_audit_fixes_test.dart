import 'dart:ui' show CheckedState, Tristate;

import 'package:dayspark/core/theme/app_colors.dart';
import 'package:dayspark/ui/r9/pages/ai_review.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrapPrimitives(Widget child) {
  return MaterialApp(
    theme: ThemeData.light().copyWith(extensions: [DsColors.light]),
    home: Scaffold(body: Center(child: child)),
  );
}

void main() {
  group('parseR9ReviewStamp', () {
    test('rejects out-of-range hours, minutes, and calendar dates', () {
      expect(parseR9ReviewStamp('2026-12-29 22:75', requireClock: true), isNull);
      expect(parseR9ReviewStamp('2026-12-29 24:00', requireClock: true), isNull);
      expect(parseR9ReviewStamp('2026-12-29 22:75'), isNull);
      expect(parseR9ReviewStamp('2026-12-29 24:00'), isNull);
      expect(parseR9ReviewStamp('2026-12-29 25:10'), isNull);
      expect(parseR9ReviewStamp('2026-12-29 10:60'), isNull);
      expect(parseR9ReviewStamp('2026-02-30 10:00'), isNull);
      expect(parseR9ReviewStamp('2026-12-29', requireClock: true), isNull);
      expect(parseR9ReviewStamp('   '), isNull);
    });

    test('parses valid date and clock values accurately', () {
      expect(
        parseR9ReviewStamp('2026-12-29 00:00', requireClock: true),
        DateTime(2026, 12, 29, 0, 0),
      );
      expect(
        parseR9ReviewStamp('2026-12-29 23:59', requireClock: true),
        DateTime(2026, 12, 29, 23, 59),
      );
      expect(
        parseR9ReviewStamp('2026-12-29T09:05', requireClock: true),
        DateTime(2026, 12, 29, 9, 5),
      );
      expect(parseR9ReviewStamp('2026-12-29'), DateTime(2026, 12, 29));
    });
  });

  group('R9 primitive semantics', () {
    testWidgets('R9Switch exposes toggled semantics state', (tester) async {
      final handle = tester.ensureSemantics();
      var value = false;
      await tester.pumpWidget(
        _wrapPrimitives(
          StatefulBuilder(
            builder: (context, setState) => R9Switch(
              value: value,
              onChanged: (next) => setState(() => value = next),
            ),
          ),
        ),
      );

      final offData = tester.getSemantics(find.byType(R9Switch)).getSemanticsData();
      expect(offData.flagsCollection.isToggled, Tristate.isFalse);

      await tester.tap(find.byType(R9Switch));
      await tester.pumpAndSettle();

      final onData = tester.getSemantics(find.byType(R9Switch)).getSemanticsData();
      expect(onData.flagsCollection.isToggled, Tristate.isTrue);
      handle.dispose();
    });

    testWidgets('R9Check exposes checked semantics state', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrapPrimitives(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              R9Check(done: false, semanticLabel: 'Open task', onTap: () {}),
              R9Check(done: true, semanticLabel: 'Done task', onTap: () {}),
            ],
          ),
        ),
      );

      final openData = tester
          .getSemantics(find.bySemanticsLabel('Open task'))
          .getSemanticsData();
      expect(openData.flagsCollection.isChecked, CheckedState.isFalse);

      final doneData = tester
          .getSemantics(find.bySemanticsLabel('Done task'))
          .getSemanticsData();
      expect(doneData.flagsCollection.isChecked, CheckedState.isTrue);
      handle.dispose();
    });

    testWidgets('R9Segmented options expose selected semantics state', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _wrapPrimitives(
          R9Segmented<String>(
            value: 'b',
            onChanged: (_) {},
            options: const [
              R9SegmentedOption('a', 'Alpha'),
              R9SegmentedOption('b', 'Beta'),
            ],
          ),
        ),
      );

      final alphaData = tester
          .getSemantics(find.text('Alpha'))
          .getSemanticsData();
      expect(alphaData.flagsCollection.isSelected, Tristate.isFalse);

      final betaData = tester
          .getSemantics(find.text('Beta'))
          .getSemanticsData();
      expect(betaData.flagsCollection.isSelected, Tristate.isTrue);
      handle.dispose();
    });
  });
}
