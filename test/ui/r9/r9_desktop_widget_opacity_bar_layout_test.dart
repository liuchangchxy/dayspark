import 'package:dayspark/domain/providers/desktop_widget_provider.dart'
    show normalizeDesktopWidgetOpacity;
import 'package:dayspark/l10n/r9_desktop_widget_strings.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_app.dart';
import 'package:dayspark/ui/r9/desktop_widget/desktop_widget_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeOpacityBarController extends ValueNotifier<int>
    implements DesktopWidgetController {
  _FakeOpacityBarController({int initialOpacity = 100})
    : _opacityPercent = initialOpacity,
      super(0);

  @override
  bool get alwaysOnTop => true;

  int _opacityPercent;

  @override
  int get opacityPercent => _opacityPercent;

  @override
  int get dataRevision => value;

  final List<({int percent, bool persist})> opacityCalls = [];

  @override
  Future<DesktopWidgetSnapshot> loadSnapshot() async =>
      DesktopWidgetSnapshot(date: DateTime(2026, 12, 31));

  @override
  Future<bool> toggle(DesktopWidgetRow row) async => true;

  @override
  Future<bool> quickAdd(String text) async => true;

  @override
  Future<void> setAlwaysOnTop(bool value) async {}

  @override
  Future<void> setOpacity(int percent, {bool persist = true}) async {
    _opacityPercent = normalizeDesktopWidgetOpacity(
      percent,
      fallback: _opacityPercent,
    );
    opacityCalls.add((percent: _opacityPercent, persist: persist));
    notifyListeners();
  }

  @override
  Future<void> close() async {}

  @override
  Future<void> openMain({String? location}) async {}

  @override
  Future<void> startDrag() async {}

  @override
  Future<void> startResize(DesktopWidgetResizeEdge edge) async {}
}

void main() {
  for (final width in const [260.0, 320.0]) {
    for (final locale in const [Locale('zh'), Locale('en')]) {
      for (final opacity in const [100, 55]) {
        testWidgets(
          'expanded opacity bar fits and stays usable at ${width.toInt()}px ${locale.languageCode} $opacity%',
          (tester) async {
            await tester.binding.setSurfaceSize(Size(width, 420));
            addTearDown(() => tester.binding.setSurfaceSize(null));

            final controller = _FakeOpacityBarController(initialOpacity: opacity);
            addTearDown(controller.dispose);
            final t = R9DesktopWidgetStrings(locale);

            await tester.pumpWidget(
              DesktopWidgetApp(
                controller: controller,
                locale: locale,
                themeMode: ThemeMode.light,
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(find.byKey(const ValueKey('desktop-widget:opacity')));
            await tester.pumpAndSettle();

            final contextLabel = '${width.toInt()}px ${locale.languageCode} $opacity%';
            expect(tester.takeException(), isNull, reason: contextLabel);

            final labelFinder = find.text(t.opacityLabel);
            final valueFinder = find.byKey(const ValueKey('desktop-widget:opacity-value'));
            final resetFinder = find.byKey(const ValueKey('desktop-widget:opacity-reset'));
            final resetTextFinder = find.descendant(
              of: resetFinder,
              matching: find.text(t.resetOpacity),
            );

            expect(labelFinder, findsOneWidget, reason: contextLabel);
            expect(valueFinder, findsOneWidget, reason: contextLabel);
            expect(resetFinder, findsOneWidget, reason: contextLabel);
            expect(resetTextFinder, findsOneWidget, reason: contextLabel);
            expect(tester.widget<Text>(valueFinder).data, t.opacityPercent(opacity));

            final labelRect = tester.getRect(labelFinder);
            final valueRect = tester.getRect(valueFinder);
            final resetRect = tester.getRect(resetFinder);
            final resetTextRect = tester.getRect(resetTextFinder);

            for (final entry in <String, Rect>{
              'label': labelRect,
              'value': valueRect,
              'reset': resetRect,
              'resetText': resetTextRect,
            }.entries) {
              expect(
                entry.value.left,
                greaterThanOrEqualTo(0),
                reason: '$contextLabel ${entry.key} clipped left: ${entry.value}',
              );
              expect(
                entry.value.right,
                lessThanOrEqualTo(width),
                reason: '$contextLabel ${entry.key} clipped right: ${entry.value}',
              );
              expect(
                entry.value.height,
                greaterThan(0),
                reason: '$contextLabel ${entry.key} zero height: ${entry.value}',
              );
            }

            // Title and value stay paired on the same row without overlapping.
            expect(
              (labelRect.center.dy - valueRect.center.dy).abs(),
              lessThan(2),
              reason: '$contextLabel label and value should stay on the same line',
            );
            expect(
              labelRect.overlaps(valueRect),
              isFalse,
              reason: '$contextLabel label overlaps value',
            );
            expect(
              labelRect.overlaps(resetRect),
              isFalse,
              reason: '$contextLabel label overlaps reset button',
            );
            expect(
              valueRect.overlaps(resetRect),
              isFalse,
              reason: '$contextLabel value overlaps reset button',
            );

            final sameRow = (resetRect.center.dy - labelRect.center.dy).abs() < 4;
            if (width == 260 && locale.languageCode == 'en') {
              // At 260px in Ahem English, the reset button wraps cleanly below.
              expect(
                sameRow,
                isFalse,
                reason: '$contextLabel should wrap reset button onto a second line',
              );
              expect(
                resetRect.top,
                greaterThanOrEqualTo(labelRect.bottom - 1),
                reason: '$contextLabel wrapped reset button should sit below label',
              );
            } else {
              // At 320px (zh/en) and 260px (zh), keep the single-row layout.
              expect(
                sameRow,
                isTrue,
                reason: '$contextLabel should keep single-row layout',
              );
              expect(
                resetRect.left,
                greaterThan(valueRect.right),
                reason: '$contextLabel reset button should stay to the right of value',
              );
            }

            final resetButton = tester.widget<TextButton>(resetFinder);
            if (opacity == 100) {
              expect(resetButton.onPressed, isNull, reason: contextLabel);
            } else {
              expect(resetButton.onPressed, isNotNull, reason: contextLabel);
              await tester.tap(resetFinder);
              await tester.pumpAndSettle();
              expect(tester.takeException(), isNull, reason: '$contextLabel after reset tap');
              expect(controller.opacityCalls, [(percent: 100, persist: true)]);
              expect(tester.widget<Text>(valueFinder).data, '100%');
            }
          },
        );
      }
    }
  }
}
