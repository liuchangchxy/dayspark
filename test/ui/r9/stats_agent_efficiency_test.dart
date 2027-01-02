import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/providers/database_provider.dart';
import 'package:dayspark/l10n/app_localizations.dart';
import 'package:dayspark/ui/r9/pages/stats_page.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_database.dart';
import '../../support/r9_harness.dart';

Future<AppDatabase> _pumpStatsPage(
  WidgetTester tester, {
  required Size size,
  required DateTime now,
  Locale locale = const Locale('zh'),
}) async {
  SharedPreferences.setMockInitialValues({
    'app_locale': locale.languageCode,
    'theme_mode': 'light',
  });
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final db = createTestDatabase();
  addTearDown(db.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        r9ClockProvider.overrideWith((ref) => now),
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: R9StatsPage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return db;
}

int _seq = 0;

Future<void> _insertRun(
  AppDatabase db, {
  required String agentName,
  String? modelId,
  String spaceId = personalSpaceSlug,
  String status = 'completed',
  int? effortMinutes,
  double? actualMinutes,
  required DateTime endedAt,
}) async {
  final n = ++_seq;
  final startedAt = endedAt.subtract(const Duration(minutes: 10));
  await db
      .into(db.agentRuns)
      .insert(
        AgentRunsCompanion.insert(
          syncId: 'run-$n',
          todoSyncId: 'todo-$n',
          claimToken: 'tok-$n',
          agentName: agentName,
          modelId: Value(modelId),
          spaceId: Value(spaceId),
          effortMinutesSnapshot: Value(effortMinutes),
          actualMinutes: Value(actualMinutes),
          status: status,
          startedAt: startedAt,
          leaseExpiresAt: startedAt.add(const Duration(minutes: 15)),
          endedAt: Value(endedAt),
          updatedAt: endedAt,
        ),
      );
}

void main() {
  final fixedNow = DateTime(2027, 1, 15, 12, 0);

  r9TestWidgets('empty state renders in zh without overflow on narrow phone', (
    tester,
  ) async {
    await _pumpStatsPage(tester, size: const Size(390, 844), now: fixedNow);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('stats:agent:empty')),
      200,
    );
    await tester.pumpAndSettle();
    expect(find.text('Agent 与模型效率'), findsOneWidget);
    expect(find.text('效率 = 预估工作量 ÷ 实际耗时'), findsOneWidget);
    expect(find.text('暂无 Agent 执行记录'), findsOneWidget);
    expect(find.byKey(const ValueKey('stats:agent:space:all')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('empty state renders in en without overflow on desktop', (
    tester,
  ) async {
    await _pumpStatsPage(
      tester,
      size: const Size(1280, 900),
      now: fixedNow,
      locale: const Locale('en'),
    );
    expect(find.text('Agent & model efficiency'), findsOneWidget);
    expect(find.text('No agent runs in this period'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    'shows weighted efficiency, success rate, avg duration, missing estimate dash, and confidence badges',
    (tester) async {
      final db = await _pumpStatsPage(
        tester,
        size: const Size(1280, 900),
        now: fixedNow,
      );

      // Group A: codex · deepseek-slow -> 3 completed + 1 failed
      // weighted efficiency = (30 + 60 + 52) / (20 + 50 + 30) = 142 / 100 = 1.42×
      // success rate = 3 / 4 = 75%, avg actual = 100 / 3 = 33.3m, confidence = medium
      await _insertRun(
        db,
        agentName: 'codex',
        modelId: 'deepseek-slow',
        effortMinutes: 30,
        actualMinutes: 20,
        endedAt: fixedNow.subtract(const Duration(hours: 2)),
      );
      await _insertRun(
        db,
        agentName: 'codex',
        modelId: 'deepseek-slow',
        effortMinutes: 60,
        actualMinutes: 50,
        endedAt: fixedNow.subtract(const Duration(hours: 1)),
      );
      await _insertRun(
        db,
        agentName: 'codex',
        modelId: 'deepseek-slow',
        effortMinutes: 52,
        actualMinutes: 30,
        endedAt: fixedNow.subtract(const Duration(minutes: 30)),
      );
      await _insertRun(
        db,
        agentName: 'codex',
        modelId: 'deepseek-slow',
        status: 'failed',
        endedAt: fixedNow.subtract(const Duration(minutes: 20)),
      );

      // Group B: claude · gemini-helium -> 1 completed with effort (low sample < 3)
      // efficiency = 15 / 12 = 1.25×, success = 100%, avg = 12m
      await _insertRun(
        db,
        agentName: 'claude',
        modelId: 'gemini-helium',
        effortMinutes: 15,
        actualMinutes: 12,
        endedAt: fixedNow.subtract(const Duration(minutes: 15)),
      );

      // Group C: worker · no-est -> 1 completed without effortMinutesSnapshot
      // efficiency = —, success = 100%, avg = 8m, confidence = none
      await _insertRun(
        db,
        agentName: 'worker',
        modelId: 'no-est',
        effortMinutes: null,
        actualMinutes: 8,
        endedAt: fixedNow.subtract(const Duration(minutes: 10)),
      );

      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('stats:agent:row:codex:deepseek-slow')),
        findsOneWidget,
      );
      expect(find.text('deepseek-slow · codex'), findsOneWidget);
      expect(find.text('1.42×'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('33.3m'), findsOneWidget);
      expect(find.text('中'), findsOneWidget);

      expect(
        find.byKey(const ValueKey('stats:agent:row:claude:gemini-helium')),
        findsOneWidget,
      );
      expect(find.text('1.25×'), findsOneWidget);
      expect(find.text('12m'), findsOneWidget);
      expect(find.text('样本不足'), findsOneWidget);

      expect(
        find.byKey(const ValueKey('stats:agent:row:worker:no-est')),
        findsOneWidget,
      );
      expect(find.text('—'), findsWidgets);
      expect(find.text('8m'), findsOneWidget);
      expect(find.text('无估算'), findsOneWidget);

      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets('period and space filters scope agent efficiency rows', (
    tester,
  ) async {
    final db = await _pumpStatsPage(
      tester,
      size: const Size(1280, 900),
      now: fixedNow,
    );

    // Custom project space activates the space filter chip row.
    await db
        .into(db.spaces)
        .insert(
          SpacesCompanion.insert(
            slug: 'dayspark',
            name: 'DaySpark',
            kind: const Value(spaceKindProject),
            sortOrder: const Value(2),
          ),
        );

    // Today in personal space
    await _insertRun(
      db,
      agentName: 'codex',
      modelId: 'model-a',
      spaceId: personalSpaceSlug,
      effortMinutes: 20,
      actualMinutes: 10,
      endedAt: fixedNow.subtract(const Duration(hours: 1)),
    );
    // Earlier this week (2027-01-12 is Tuesday, fixedNow is Friday 2027-01-15) in custom space
    await _insertRun(
      db,
      agentName: 'antigravity',
      modelId: 'model-b',
      spaceId: 'dayspark',
      effortMinutes: 30,
      actualMinutes: 15,
      endedAt: DateTime(2027, 1, 12, 10),
    );
    // Earlier this month (2027-01-03 is Sunday of prior week) in custom space
    await _insertRun(
      db,
      agentName: 'monthbot',
      modelId: 'model-c',
      spaceId: 'dayspark',
      effortMinutes: 40,
      actualMinutes: 20,
      endedAt: DateTime(2027, 1, 3, 10),
    );

    await tester.pumpAndSettle();

    // Day period shows only today's run.
    expect(find.text('model-a · codex'), findsOneWidget);
    expect(find.text('model-b · antigravity'), findsNothing);
    expect(find.text('model-c · monthbot'), findsNothing);

    // Week period includes Tuesday's run.
    await tester.tap(find.byKey(const ValueKey('stats:period:week')));
    await tester.pumpAndSettle();
    expect(find.text('model-a · codex'), findsOneWidget);
    expect(find.text('model-b · antigravity'), findsOneWidget);
    expect(find.text('model-c · monthbot'), findsNothing);

    // Month period includes Jan 3rd run.
    await tester.tap(find.byKey(const ValueKey('stats:period:month')));
    await tester.pumpAndSettle();
    expect(find.text('model-a · codex'), findsOneWidget);
    expect(find.text('model-b · antigravity'), findsOneWidget);
    expect(find.text('model-c · monthbot'), findsOneWidget);

    // Switch space filter to custom space 'dayspark'.
    final daysparkChip = find.byKey(
      const ValueKey('stats:agent:space:dayspark'),
    );
    await tester.ensureVisible(daysparkChip);
    await tester.pumpAndSettle();
    await tester.tap(daysparkChip);
    await tester.pumpAndSettle();
    expect(find.text('model-a · codex'), findsNothing);
    expect(find.text('model-b · antigravity'), findsOneWidget);
    expect(find.text('model-c · monthbot'), findsOneWidget);

    // Switch back to all spaces.
    final allSpacesChip = find.byKey(const ValueKey('stats:agent:space:all'));
    await tester.ensureVisible(allSpacesChip);
    await tester.pumpAndSettle();
    await tester.tap(allSpacesChip);
    await tester.pumpAndSettle();
    expect(find.text('model-a · codex'), findsOneWidget);
    expect(find.text('model-b · antigravity'), findsOneWidget);
    expect(find.text('model-c · monthbot'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('narrow 390px phone wraps long names and metrics without overflow', (
    tester,
  ) async {
    final db = await _pumpStatsPage(
      tester,
      size: const Size(390, 844),
      now: fixedNow,
    );
    await db
        .into(db.spaces)
        .insert(
          SpacesCompanion.insert(
            slug: 'engineering',
            name: 'Engineering Space',
            kind: const Value(spaceKindProject),
            sortOrder: const Value(2),
          ),
        );
    await _insertRun(
      db,
      agentName: 'very-long-autonomous-agent-runner',
      modelId: 'very-long-experimental-model-identifier-v4',
      spaceId: 'engineering',
      effortMinutes: 45,
      actualMinutes: 30,
      endedAt: fixedNow.subtract(const Duration(minutes: 5)),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(
        const ValueKey(
          'stats:agent:row:very-long-autonomous-agent-runner:very-long-experimental-model-identifier-v4',
        ),
      ),
      200,
    );
    await tester.pumpAndSettle();

    expect(find.text('1.50×'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.text('30m'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
