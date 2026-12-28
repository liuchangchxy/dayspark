import 'package:dayspark/ui/r9/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('motion tokens share one ordered set of durations', () {
    expect(R9Motion.fast, const Duration(milliseconds: 140));
    expect(R9Motion.pageOut, lessThan(R9Motion.page));
    expect(R9Motion.page, const Duration(milliseconds: 220));
    expect(R9Motion.sheetOut, lessThan(R9Motion.sheetIn));
    expect(R9Motion.sheetIn, const Duration(milliseconds: 200));
    expect(R9Motion.dialog, const Duration(milliseconds: 150));
    expect(R9Motion.enter, isNot(R9Motion.exit));
  });

  testWidgets('reduced motion zeroes durations and removes layer animations', (
    tester,
  ) async {
    late BuildContext normal;
    late BuildContext reduced;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(),
          child: Builder(
            builder: (context) {
              normal = context;
              return MediaQuery(
                data: const MediaQueryData(disableAnimations: true),
                child: Builder(
                  builder: (context) {
                    reduced = context;
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      ),
    );

    expect(R9Motion.reduce(normal), isFalse);
    expect(R9Motion.of(normal, R9Motion.page), R9Motion.page);
    expect(
      R9Motion.sheetStyle(normal),
      const AnimationStyle(
        duration: R9Motion.sheetIn,
        reverseDuration: R9Motion.sheetOut,
      ),
    );
    expect(
      R9Motion.dialogStyle(normal),
      const AnimationStyle(
        duration: R9Motion.dialog,
        reverseDuration: R9Motion.dialog,
      ),
    );

    expect(R9Motion.reduce(reduced), isTrue);
    expect(R9Motion.of(reduced, R9Motion.page), Duration.zero);
    expect(R9Motion.sheetStyle(reduced), AnimationStyle.noAnimation);
    expect(R9Motion.dialogStyle(reduced), AnimationStyle.noAnimation);
  });
}
