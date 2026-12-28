import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dayspark/infrastructure/platform/shared_text_intake.dart';

import '../../support/r9_harness.dart';

final class _FakeIntake implements SharedTextIntake {
  _FakeIntake(this.initial);

  final String? initial;
  void Function(String text)? listener;

  @override
  Future<String?> consumeInitial() async => initial;

  @override
  void setListener(void Function(String text)? listener) {
    this.listener = listener;
  }
}

void main() {
  test('shared text becomes a prefilled quick capture query', () {
    expect(sharedTextComposerQuery(null), isNull);
    expect(sharedTextComposerQuery('   '), isNull);
    expect(sharedTextComposerQuery('  Buy milk \n'), {
      'composer': 'todo',
      'quickAdd': '1',
      'summary': 'Buy milk',
    });
  });

  r9TestWidgets('shared text opens the capture prefilled', (tester) async {
    final intake = _FakeIntake('Buy milk');
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: [sharedTextIntakeProvider.overrideWithValue(intake)],
    );
    await tester.pumpAndSettle();
    expect(find.text('Buy milk'), findsWidgets);
  });

  r9TestWidgets('foreground share reopens capture with the new text', (
    tester,
  ) async {
    final intake = _FakeIntake(null);
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      overrides: [sharedTextIntakeProvider.overrideWithValue(intake)],
    );
    await tester.pumpAndSettle();
    intake.listener?.call('Call the dentist');
    await tester.pumpAndSettle();
    expect(find.text('Call the dentist'), findsWidgets);
  });
}
