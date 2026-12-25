import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// R13-5 P2-6: the seven accent chips must fit on one row in English on
/// desktop, without a RenderFlex overflow.
void main() {
  r9TestWidgets('English desktop appearance keeps all seven accents on one row', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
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
}
