import 'dart:async';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/ai_provider.dart';
import 'package:dayspark/domain/providers/feature_flags_provider.dart';
import 'package:dayspark/ui/r9/pages/ai_page.dart';
import 'package:dayspark/ui/r9/pages/settings_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// The 我的 hub is a directory, not a settings list: four captioned groups,
/// each entry carrying one live value, and every entry opening its own
/// sub-page that returns here (me.js `meView` / `ME_GROUPS`).
void main() {
  Future<void> openMe(WidgetTester tester) async {
    await tester.tap(find.text('Me'));
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(
      find.text(label),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  r9TestWidgets('the hub groups entries and shows live values', (tester) async {
    final db = await pumpR9App(tester, locale: const Locale('en'));
    await seedTodo(db, summary: 'A live to-do');
    await db.into(db.tags).insert(
      TagsCompanion.insert(name: 'Thesis', color: const Value('#5F7183')),
    );
    await tester.pumpAndSettle();

    await openMe(tester);

    expect(find.text('Me'), findsWidgets);
    expect(find.text('ACCOUNT & SERVICES'), findsOneWidget);
    expect(find.text('MANAGE'), findsOneWidget);
    expect(find.text('Not signed in'), findsWidgets);
    // One calendar and one tag, shown as live counts on their entries.
    expect(find.text('Calendars'), findsWidgets);
    expect(find.text('1'), findsWidgets);
    expect(find.text('Trash'), findsWidgets);
    expect(find.text('0'), findsWidgets);

    await scrollTo(tester, 'PREFERENCES');
    expect(find.text('PREFERENCES'), findsOneWidget);
    await scrollTo(tester, 'DATA & APP');
    expect(find.text('DATA & APP'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
  });

  r9TestWidgets('an entry opens its settings section and returns', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await openMe(tester);

    await tester.tap(find.text('Calendars').first);
    await tester.pumpAndSettle();

    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.text('MY CALENDARS'), findsOneWidget);

    // The section's own back arrow returns straight to the hub — on the phone
    // the prototype has no settings index page in between.
    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('ACCOUNT & SERVICES'), findsOneWidget);
  });

  r9TestWidgets('returning from a section restores the hub scroll position', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await openMe(tester);

    await scrollTo(tester, 'About');
    final offset = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    expect(offset, greaterThan(0));

    await tester.tap(find.text('About').first);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();

    // The hub is rebuilt when its sub-page closes; the prototype restores
    // `S.mobMeScroll` so the user lands where they left off.
    expect(
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels,
      closeTo(offset, 1),
    );
    expect(find.text('About'), findsOneWidget);
  });

  r9TestWidgets('account and AI entries open their auxiliary pages', (
    tester,
  ) async {
    await pumpR9App(
      tester,
      locale: const Locale('en'),
      preferences: const {'feature_aiAssistant': true},
    );
    await openMe(tester);

    expect(find.text('Online not configured'), findsOneWidget);
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();
    expect(find.text('One sentence'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back).first);
    await tester.pumpAndSettle();
    expect(find.text('ACCOUNT & SERVICES'), findsOneWidget);

    await tester.tap(find.text('Sync').first);
    await tester.pumpAndSettle();
    expect(find.text('Sync'), findsWidgets);
    expect(find.text('Server'), findsOneWidget);
  });

  r9TestWidgets('AI row reflects the online layer state', (tester) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await openMe(tester);

    // No saved config (even with the switch off): reports unconfigured, never
    // "Online off" or a bare "On", and keeps the offline AI entry tappable.
    expect(find.text('Online not configured'), findsOneWidget);
    expect(find.text('On'), findsNothing);
    expect(find.text('Online connected'), findsNothing);
    await tester.tap(find.text('AI assistant').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
  });

  r9TestWidgets('AI row shows configured-off state (zh)', (tester) async {
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: const {'feature_aiAssistant': false},
      secureStorage: const {
        'ai_api_key': 'sk-test',
        'ai_base_url': 'https://api.example.com/v1',
        'ai_model': 'mock-off',
      },
    );
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('在线已关闭'), findsOneWidget);
    expect(find.textContaining('在线已连接'), findsNothing);
    await tester.tap(find.text('AI 助手').last);
    await tester.pumpAndSettle();
    expect(find.byType(R9AiPage), findsOneWidget);
  });

  r9TestWidgets(
    'AI row shows enabled state without claiming connected (zh)',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        preferences: const {'feature_aiAssistant': true},
        secureStorage: const {
          'ai_api_key': 'sk-test',
          'ai_base_url': 'https://api.example.com/v1',
          'ai_model': 'mock-on',
        },
      );
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('在线已启用'), findsOneWidget);
      expect(find.textContaining('在线已连接'), findsNothing);
    },
  );

  r9TestWidgets(
    'AI row shows unconfigured when switch is off and no config exists (zh)',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        preferences: const {'feature_aiAssistant': false},
      );
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('在线未配置'), findsOneWidget);
      expect(find.text('在线已关闭'), findsNothing);
    },
  );

  r9TestWidgets('AI row shows loading while AI config is reading (zh)', (
    tester,
  ) async {
    final configCompleter = Completer<AiConfig?>();
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      preferences: const {'feature_aiAssistant': true},
      overrides: [
        aiConfigProvider.overrideWith((ref) => configCompleter.future),
      ],
    );
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump();
    expect(find.text('正在检查在线状态…'), findsOneWidget);
    expect(find.text('在线未配置'), findsNothing);
    expect(find.text('在线已关闭'), findsNothing);
    configCompleter.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('在线未配置'), findsOneWidget);
  });

  r9TestWidgets('AI row shows loading while feature flags are reading (zh)', (
    tester,
  ) async {
    final flagsCompleter = Completer<FeatureFlags>();
    await pumpR9App(
      tester,
      locale: const Locale('zh'),
      overrides: [
        featureFlagsProvider.overrideWith((ref) => flagsCompleter.future),
      ],
    );
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump();
    expect(find.text('正在检查在线状态…'), findsOneWidget);
    flagsCompleter.complete(FeatureFlags(const {}));
    await tester.pumpAndSettle();
    expect(find.text('在线未配置'), findsOneWidget);
  });

  r9TestWidgets(
    'AI row surfaces config read error and keeps offline AI entry accessible (zh)',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('zh'),
        preferences: const {'feature_aiAssistant': true},
        overrides: [
          aiConfigProvider.overrideWith(
            (ref) async => throw Exception('secure storage failed'),
          ),
        ],
      );
      await tester.tap(find.text('我的'));
      await tester.pumpAndSettle();
      expect(find.text('在线状态读取失败'), findsOneWidget);
      expect(find.text('在线未配置'), findsNothing);
      expect(find.text('在线已关闭'), findsNothing);
      expect(find.textContaining('在线已连接'), findsNothing);

      // Offline AI entry remains tappable during read errors.
      await tester.tap(find.text('AI 助手').last);
      await tester.pumpAndSettle();
      expect(find.byType(R9AiPage), findsOneWidget);
      expect(find.text('一句话'), findsOneWidget);
    },
  );

  r9TestWidgets(
    'AI row surfaces feature flags read error and keeps offline AI entry accessible (en)',
    (tester) async {
      await pumpR9App(
        tester,
        locale: const Locale('en'),
        overrides: [
          featureFlagsProvider.overrideWith(
            (ref) async => throw Exception('prefs failed'),
          ),
        ],
      );
      await openMe(tester);
      expect(find.text('Online status unavailable'), findsOneWidget);
      expect(find.text('Online not configured'), findsNothing);
      expect(find.text('Online off'), findsNothing);
      await tester.tap(find.text('AI assistant').last);
      await tester.pumpAndSettle();
      expect(find.byType(R9AiPage), findsOneWidget);
    },
  );

  r9TestWidgets('Appearance is a first-level Me entry, not under Preferences', (
    tester,
  ) async {
    await pumpR9App(tester, locale: const Locale('en'));
    await openMe(tester);

    // Appearance has its own caption group, and that group sits above the
    // Preferences caption (where General lives) instead of beside General.
    await scrollTo(tester, 'PERSONALIZATION');
    expect(find.text('PERSONALIZATION'), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    final appearanceY = tester.getTopLeft(find.text('Appearance')).dy;
    final personalizationY = tester.getTopLeft(find.text('PERSONALIZATION')).dy;
    expect(appearanceY, greaterThan(personalizationY));

    await scrollTo(tester, 'PREFERENCES');
    expect(find.text('PREFERENCES'), findsOneWidget);
    final generalY = tester.getTopLeft(find.text('General')).dy;
    final prefsY = tester.getTopLeft(find.text('PREFERENCES')).dy;
    expect(generalY, greaterThan(prefsY));

    await scrollTo(tester, 'Appearance');
    await tester.tap(find.text('Appearance').first);
    await tester.pumpAndSettle();
    expect(find.byType(R9SettingsPage), findsOneWidget);
    expect(find.text('THEME STYLE'), findsOneWidget);
  });
}
