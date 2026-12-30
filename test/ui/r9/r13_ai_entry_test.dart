import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/r9_harness.dart';

/// R13-3: the AI switch controls the online layer only. Toggling it in AI
/// settings must update the Me hub row (no stale "On" while the switch is
/// off), and the global AI entry must stay visible in both states.
void main() {
  r9TestWidgets('toggling the switch off in AI settings updates Me', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
    );

    // Me → AI assistant row reports the enabled-but-unconfigured state.
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    expect(find.text('Online not configured'), findsOneWidget);

    // Open the assistant page, then its single proposal-mode configure entry.
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
    await tester.tap(find.byTooltip('Configure'));
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);

    // The toggle is labelled with its online scope and flips the persisted flag.
    expect(find.text('Enable AI assistant'), findsOneWidget);
    expect(find.textContaining('Scope: online generation'), findsOneWidget);
    await tester.tap(find.text('Enable AI assistant'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('feature_aiAssistant'), isFalse);

    // Back from settings lands on the assistant page still explicitly noting
    // unconfigured (since no model config is saved), while offering proposals.
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
    expect(
      find.text('Local rules available · Online not configured'),
      findsOneWidget,
    );

    // Back to Me: with no model configured, the row stays unconfigured rather
    // than claiming "Online off" or a stale "On".
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('Online not configured'), findsOneWidget);
    expect(find.text('Online off'), findsNothing);
    expect(find.text('Online enabled'), findsNothing);

    // The global AI entry stays visible while the switch is off.
    expect(find.byKey(const ValueKey('r9-ai-entry')), findsOneWidget);
  });

  r9TestWidgets('configured and enabled shows enabled in Me and on the AI page without claiming connected', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
      secureStorage: const {
        'ai_api_key': 'sk-test',
        'ai_base_url': 'https://api.example.com/v1',
        'ai_model': 'demo-model',
      },
    );

    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
    expect(find.text('Online enabled'), findsOneWidget);
    expect(find.text('Online'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('r9-ai-entry')));
    await tester.pumpAndSettle();
    expect(
      find.text('Local rules available · Online enabled'),
      findsOneWidget,
    );
    expect(find.textContaining('Online connected'), findsNothing);
  });
}
