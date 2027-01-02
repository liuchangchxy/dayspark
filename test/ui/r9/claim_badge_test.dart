import 'dart:convert';

import 'package:dayspark/data/local/database/app_database.dart';
import 'package:dayspark/domain/mcp/local_mcp_shuttle.dart';
import 'package:dayspark/ui/r9/primitives.dart';
import 'package:dayspark/ui/r9/state.dart';
import 'package:dayspark/ui/r9/widgets.dart';
import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/r9_harness.dart';

/// W3: R9 claim badge, detail executionlease block and force-release entry.
void main() {
  final fixedNow = DateTime.utc(2027, 1, 2, 10, 0);

  Future<Todo> seedClaimedTodo(
    AppDatabase db, {
    required String summary,
    required String agent,
    String? model,
    required DateTime claimedAt,
    required DateTime expiresAt,
    String? token,
    String? syncId,
  }) async {
    final calendarId = (await db.select(db.calendars).get()).first.id;
    final id = await db
        .into(db.todos)
        .insert(
          TodosCompanion.insert(
            calendarId: calendarId,
            summary: summary,
            syncId: Value(syncId),
            aiAutonomy: const Value(aiAutonomyAutonomous),
            claimedByAgent: Value(agent),
            claimedByModel: Value(model),
            claimToken: Value(token),
            claimedAt: Value(claimedAt),
            claimExpiresAt: Value(expiresAt),
          ),
        );
    return (db.select(db.todos)..where((t) => t.id.equals(id))).getSingle();
  }

  Future<void> seedRunningAgentRun(
    AppDatabase db, {
    required Todo todo,
    required String syncId,
    required String token,
    required DateTime startedAt,
    required DateTime expiresAt,
    String agent = 'codex',
    String model = 'deepseek-slow',
  }) async {
    await db
        .into(db.agentRuns)
        .insert(
          AgentRunsCompanion.insert(
            syncId: syncId,
            todoSyncId: todo.syncId!,
            todoId: Value(todo.id),
            claimToken: token,
            agentName: agent,
            modelId: Value(model),
            status: AgentRunStatus.running.wireName,
            startedAt: startedAt,
            leaseExpiresAt: expiresAt,
            updatedAt: startedAt,
          ),
        );
  }

  Future<void> openTodoPage(WidgetTester tester) async {
    await tester.tap(find.text('To-dos').last);
    await tester.pumpAndSettle();
  }

  Finder rowOf(String title) =>
      find.ancestor(of: find.text(title), matching: find.byType(R9TodoRow));

  r9TestWidgets('unclaimed todos render no claim badge', (tester) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
    );
    await seedTodo(db, summary: 'Plain task', dueDate: fixedNow);
    await tester.pumpAndSettle();
    await openTodoPage(tester);

    expect(find.byType(R9ClaimBadge), findsNothing);
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('active claim badge shows agent, model and minutes left', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
    );
    await seedClaimedTodo(
      db,
      summary: 'Claimed task',
      agent: 'codex',
      model: 'deepseek-slow',
      claimedAt: fixedNow,
      expiresAt: fixedNow.add(const Duration(minutes: 12)),
    );
    await tester.pumpAndSettle();
    await openTodoPage(tester);

    final badges = find.descendant(
      of: rowOf('Claimed task'),
      matching: find.byType(R9ClaimBadge),
    );
    expect(badges, findsOneWidget);
    expect(
      find.descendant(
        of: badges,
        matching: find.text('codex · deepseek-slow · 12 min left'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets('expired claim badge warns with timer-off icon', (
    tester,
  ) async {
    final db = await pumpR9App(
      tester,
      locale: const Locale('en'),
      desktop: true,
      overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
    );
    await seedClaimedTodo(
      db,
      summary: 'Expired task',
      agent: 'antigravity',
      claimedAt: fixedNow.subtract(const Duration(minutes: 20)),
      expiresAt: fixedNow.subtract(const Duration(minutes: 5)),
    );
    await tester.pumpAndSettle();
    await openTodoPage(tester);

    final badges = find.descendant(
      of: rowOf('Expired task'),
      matching: find.byType(R9ClaimBadge),
    );
    expect(badges, findsOneWidget);
    expect(
      find.descendant(
        of: badges,
        matching: find.text('antigravity · Lease expired'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: badges,
        matching: find.byIcon(Icons.timer_off_outlined),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  r9TestWidgets(
    '390px narrow screen with very long agent/model does not overflow',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
      );
      await seedClaimedTodo(
        db,
        summary: 'Long claim badge label on a narrow phone screen',
        agent: 'extremely-long-agent-identifier-for-narrow-layout-check',
        model: 'very-long-model-identifier-that-should-ellipsise-cleanly',
        claimedAt: fixedNow,
        expiresAt: fixedNow.add(const Duration(minutes: 9)),
      );
      await tester.pumpAndSettle();
      await openTodoPage(tester);

      expect(find.byType(R9ClaimBadge), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  r9TestWidgets(
    'detail force release clears 5 lease cols and marks run force_released',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
      );
      final todo = await seedClaimedTodo(
        db,
        summary: 'Leased detail task',
        agent: 'codex',
        model: 'deepseek-slow',
        token: 'tok-ui-force',
        syncId: 'todo-ui-force',
        claimedAt: fixedNow,
        expiresAt: fixedNow.add(const Duration(minutes: 15)),
      );
      await seedRunningAgentRun(
        db,
        todo: todo,
        syncId: 'run-ui-force',
        token: 'tok-ui-force',
        startedAt: fixedNow,
        expiresAt: fixedNow.add(const Duration(minutes: 15)),
      );
      await tester.pumpAndSettle();
      await openTodoPage(tester);
      await tester.tap(find.text('Leased detail task').first);
      await tester.pumpAndSettle();

      expect(find.text('Active claim · In progress'), findsOneWidget);
      expect(find.text('Force release'), findsOneWidget);

      await tester.tap(find.text('Force release'));
      await tester.pumpAndSettle();

      expect(find.text('Claim released'), findsOneWidget);
      expect(find.byType(R9ClaimBadge), findsNothing);

      final refreshed = await (db.select(
        db.todos,
      )..where((t) => t.id.equals(todo.id))).getSingle();
      expect(refreshed.claimedByAgent, isNull);
      expect(refreshed.claimedByModel, isNull);
      expect(refreshed.claimToken, isNull);
      expect(refreshed.claimedAt, isNull);
      expect(refreshed.claimExpiresAt, isNull);

      final run = await (db.select(
        db.agentRuns,
      )..where((r) => r.syncId.equals('run-ui-force'))).getSingle();
      expect(run.status, AgentRunStatus.forceReleased.wireName);
    },
  );

  r9TestWidgets(
    'LocalMcpShuttle claim is visible in UI and force release closes loop',
    (tester) async {
      final db = await pumpR9App(
        tester,
        locale: const Locale('en'),
        desktop: true,
        overrides: [r9ClockProvider.overrideWith((ref) => fixedNow)],
      );
      final shuttle = LocalMcpShuttle(db);
      Future<Map<String, dynamic>> callTool(
        String name,
        Map<String, Object?> args,
      ) async {
        final response = await shuttle.handleJsonRpc(
          jsonEncode(<String, Object?>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': <String, Object?>{'name': name, 'arguments': args},
          }),
        );
        expect(response.statusCode, 200, reason: response.body);
        final decoded = jsonDecode(response.body) as Map<String, dynamic>;
        final result = decoded['result'] as Map<String, dynamic>;
        expect(result['isError'], isNot(true), reason: response.body);
        final content = result['content'] as List;
        return jsonDecode(
              (content.first as Map<String, dynamic>)['text'] as String,
            )
            as Map<String, dynamic>;
      }

      final created = await callTool('create_task', <String, Object?>{
        'title': 'Shuttle dispatched task',
        'ai_autonomy': 'autonomous',
      });
      final taskId = (created['task'] as Map)['task_id'] as String;

      final claimed = await callTool('claim_next_task', <String, Object?>{
        'agent_name': 'claude-code',
        'model_id': 'claude-sonnet-5-6',
        'lease_seconds': 900,
      });
      expect((claimed['task'] as Map)['task_id'], taskId);
      expect((claimed['claim'] as Map)['agent_name'], 'claude-code');
      final claimedTodo = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals(taskId))).getSingle();
      expect(claimedTodo.claimedByAgent, 'claude-code');
      expect(claimedTodo.claimExpiresAt, isNotNull);
      await tester.pumpAndSettle();
      await openTodoPage(tester);
      await tester.tap(find.text('Shuttle dispatched task').first);
      await tester.pumpAndSettle();

      expect(find.text('Active claim · Lease expired'), findsOneWidget);
      expect(
        find.textContaining('claude-code · claude-sonnet-5-6'),
        findsWidgets,
      );

      await tester.tap(find.text('Force release'));
      await tester.pumpAndSettle();

      expect(find.text('Claim released'), findsOneWidget);
      final refreshed = await (db.select(
        db.todos,
      )..where((t) => t.syncId.equals(taskId))).getSingle();
      expect(refreshed.claimedByAgent, isNull);
      expect(refreshed.claimToken, isNull);
      final runs = await (db.select(
        db.agentRuns,
      )..where((r) => r.todoSyncId.equals(taskId))).get();
      expect(runs, hasLength(1));
      expect(runs.single.status, AgentRunStatus.forceReleased.wireName);

      // Once released, the shuttle can claim it again cleanly.
      final reclaimed = await callTool('claim_next_task', <String, Object?>{
        'agent_name': 'codex',
        'lease_seconds': 900,
      });
      expect((reclaimed['task'] as Map)['task_id'], taskId);
      expect((reclaimed['claim'] as Map)['agent_name'], 'codex');
    },
  );
}
