import 'package:dayspark/infrastructure/platform/desktop_shell_service.dart';
import 'package:dayspark/l10n/r9_voice_strings.dart';
import 'package:dayspark/ui/r9/desktop_capture.dart';
import 'package:dayspark/ui/r9/pages/capture.dart';
import 'package:dayspark/ui/r9/pages/composer.dart';
import 'package:dayspark/ui/r9/shell.dart';
import 'package:dayspark/ui/r9/voice_input.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

const _quickCaptureQuery = {'composer': 'todo', 'quickAdd': '1'};

class _FakeDesktopShell implements DesktopShellService {
  @override
  bool get isSupported => true;

  @override
  Future<void> initialize({
    required VoidCallback onCaptureRequested,
    required Future<void> Function() onQuit,
    VoidCallback? onCaptureDismissed,
    VoidCallback? onAddDesktopWidget,
    Future<void> Function()? onHideToTray,
  }) async {}

  @override
  Future<bool> isMainWindowVisible() async => true;

  @override
  Future<void> showMainWindow() async {}

  @override
  Future<void> hideToTray() async {}

  @override
  Future<DesktopCaptureWindowState> enterCaptureMode() async =>
      DesktopCaptureWindowState.empty;

  @override
  Future<void> exitCaptureMode(
    DesktopCaptureWindowState previous, {
    bool restoreFocus = true,
  }) async {}

  @override
  Future<void> beginCaptureDrag() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  group('voice target mapping', () {
    test('each platform maps to its own guidance bucket', () {
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.android),
        R9VoiceTarget.android,
      );
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.iOS),
        R9VoiceTarget.iOS,
      );
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.windows),
        R9VoiceTarget.windows,
      );
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.macOS),
        R9VoiceTarget.macOS,
      );
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.linux),
        R9VoiceTarget.linux,
      );
      expect(
        r9VoiceTargetOn(isWeb: false, platform: TargetPlatform.fuchsia),
        R9VoiceTarget.other,
      );
    });

    test('web wins over the platform reported by the browser', () {
      for (final platform in TargetPlatform.values) {
        expect(
          r9VoiceTargetOn(isWeb: true, platform: platform),
          R9VoiceTarget.web,
        );
      }
    });

    test('default provider follows debugDefaultTargetPlatformOverride', () {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(r9VoiceTargetProvider), R9VoiceTarget.windows);
    });
  });

  group('voice guidance copy', () {
    const zh = R9VoiceStrings(Locale('zh'));
    const en = R9VoiceStrings(Locale('en'));

    test('every platform has distinct Chinese and English guidance', () {
      for (final target in R9VoiceTarget.values) {
        final zhText = zh.voiceHintFor(target);
        final enText = en.voiceHintFor(target);
        expect(zhText, isNotEmpty);
        expect(enText, isNotEmpty);
        expect(zhText, isNot(enText));
        // Guidance must stay honest: it never claims in-app recording.
        if (target == R9VoiceTarget.web) {
          expect(zhText, contains('不直接录音'));
        } else {
          expect(zhText, contains('不录音'));
          expect(enText, contains('never records'));
        }
      }
      expect(zh.voiceHintFor(R9VoiceTarget.windows), contains('Win + H'));
      expect(en.voiceHintFor(R9VoiceTarget.windows), contains('Win + H'));
      expect(zh.voiceHintFor(R9VoiceTarget.android), contains('麦克风'));
      expect(en.voiceHintFor(R9VoiceTarget.android), contains('microphone'));
      expect(zh.voiceHintFor(R9VoiceTarget.iOS), contains('听写'));
      expect(en.voiceHintFor(R9VoiceTarget.iOS), contains('dictation'));
      expect(zh.voiceHintFor(R9VoiceTarget.macOS), contains('Fn'));
      expect(en.voiceHintFor(R9VoiceTarget.macOS), contains('Fn'));
      expect(zh.voiceHintFor(R9VoiceTarget.web), contains('网页版不直接录音'));
      expect(en.voiceHintFor(R9VoiceTarget.web), contains('does not record'));
    });

    test('shared labels switch language', () {
      expect(zh.voiceInput, '语音输入');
      expect(en.voiceInput, 'Voice input');
      expect(zh.gotIt, '知道了');
      expect(en.gotIt, 'Got it');
    });
  });

  group('L0 capture voice hint', () {
    r9TestWidgets('mic entry reveals platform guidance without recording', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        initialQuery: _quickCaptureQuery,
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.windows),
        ],
      );
      final mic = find.byTooltip('语音输入');
      expect(mic, findsOneWidget);
      expect(find.byType(R9VoiceHint), findsNothing);
      expect(tester.getSize(mic).height, greaterThanOrEqualTo(48));

      await tester.tap(mic);
      await tester.pumpAndSettle();

      expect(find.byType(R9VoiceHint), findsOneWidget);
      expect(find.textContaining('Win + H'), findsOneWidget);
      expect(find.textContaining('不录音'), findsOneWidget);
      // Guidance is not a recording state and never writes anything.
      expect(find.textContaining('录音中'), findsNothing);
      expect(await db.select(db.todos).get(), isEmpty);
      // The title field keeps focus so the system dictation can type into it.
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);

      await tester.enterText(find.byType(TextField), '用语音记一条');
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.byType(R9VoiceHint), findsNothing);
      expect(find.byType(R9CaptureSurface), findsOneWidget);
    });

    r9TestWidgets('Android guidance points at the keyboard microphone', (
      tester,
    ) async {
      await pumpR9App(
        tester,
        initialQuery: _quickCaptureQuery,
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.android),
        ],
      );
      await tester.tap(find.byTooltip('语音输入'));
      await tester.pumpAndSettle();
      expect(find.textContaining('系统键盘语音输入'), findsOneWidget);
      expect(find.textContaining('麦克风键'), findsOneWidget);
    });

    r9TestWidgets('English locale shows English guidance', (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        initialQuery: _quickCaptureQuery,
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.iOS),
        ],
      );
      await tester.tap(find.byTooltip('Voice input'));
      await tester.pumpAndSettle();
      expect(find.textContaining('microphone key'), findsOneWidget);
      expect(find.textContaining('never records'), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);
    });

    r9TestWidgets('web degrades to safe browser/OS guidance', (tester) async {
      await pumpR9App(
        tester,
        initialQuery: _quickCaptureQuery,
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.web),
        ],
      );
      await tester.tap(find.byTooltip('语音输入'));
      await tester.pumpAndSettle();
      expect(find.textContaining('网页版不直接录音'), findsOneWidget);
      expect(find.textContaining('Win + H'), findsNothing);
    });
  });

  group('L1 composer voice hint', () {
    r9TestWidgets('desktop composer shows guidance and keeps the draft', (
      tester,
    ) async {
      final db = await pumpR9App(
        tester,
        desktop: true,
        initialQuery: const {'composer': 'todo'},
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.windows),
        ],
      );
      final mic = find.byTooltip('语音输入');
      expect(mic, findsOneWidget);
      expect(find.byType(R9VoiceHint), findsNothing);

      await tester.enterText(find.byType(TextField).first, '写周报');
      await tester.pump();
      await tester.tap(mic);
      await tester.pumpAndSettle();

      expect(find.byType(R9VoiceHint), findsOneWidget);
      expect(find.textContaining('Win + H'), findsOneWidget);
      expect(await db.select(db.todos).get(), isEmpty);

      // Tapping again collapses the guidance.
      await tester.tap(mic);
      await tester.pumpAndSettle();
      expect(find.byType(R9VoiceHint), findsNothing);
    });

    r9TestWidgets('mobile composer sheet shows guidance for iOS', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpR9App(
        tester,
        overrides: [
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.iOS),
        ],
      );
      await tester.tap(find.text('记一件事……'));
      await tester.pumpAndSettle();
      expect(find.byType(R9ComposerSurface), findsOneWidget);

      await tester.tap(find.byTooltip('语音输入'));
      await tester.pumpAndSettle();
      expect(find.byType(R9VoiceHint), findsOneWidget);
      expect(find.textContaining('听写'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('compact L0 window', () {
    r9TestWidgets('voice hint fits the 420x180 window and keeps save reachable', (
      tester,
    ) async {
      final shell = _FakeDesktopShell();
      await pumpR9App(
        tester,
        desktop: true,
        overrides: [
          desktopShellServiceProvider.overrideWithValue(shell),
          r9VoiceTargetProvider.overrideWithValue(R9VoiceTarget.windows),
        ],
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(R9AppShell)),
      );
      await container
          .read(r9DesktopCaptureModeProvider.notifier)
          .requestCapture();
      tester.view.physicalSize = const Size(420, 180);
      await tester.pumpAndSettle();

      final mic = find.byTooltip('语音输入');
      expect(mic, findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(mic);
      await tester.pumpAndSettle();
      expect(find.byType(R9VoiceHint), findsOneWidget);
      expect(find.textContaining('Win + H'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('保存').hitTestable(), findsOneWidget);
    });
  });
}
