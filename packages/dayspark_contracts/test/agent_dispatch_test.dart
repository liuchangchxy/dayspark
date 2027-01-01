import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('RecordType.agentRun and SyncCapability.agentDispatchV1', () {
    test('wire name and JSON roundtrip for RecordType.agentRun', () {
      expect(RecordType.agentRun.wireName, 'agent_run');
      expect(recordTypeFromJson('agent_run', 'type'), RecordType.agentRun);

      final record = SyncRecord(
        id: 'run-1',
        type: RecordType.agentRun,
        payload: const {'status': 'running'},
        rev: 1,
        deleted: false,
        serverTs: DateTime.utc(2027, 1, 2),
      );
      final restored = SyncRecord.fromJson(record.toJson());
      expect(restored.type, RecordType.agentRun);
      expect(record.toJson()['type'], 'agent_run');
    });

    test('capability and MCP error code constants match contract', () {
      expect(SyncCapability.agentDispatchV1, 'agent_dispatch_v1');
      expect(mcpCodeClaimConflict, 'CLAIM_CONFLICT');
      expect(mcpCodeClaimInvalidToken, 'CLAIM_INVALID_TOKEN');
      expect(mcpCodeClaimExpired, 'CLAIM_EXPIRED');
      expect(kDefaultAgentLeaseSeconds, 900);
      expect(kMinAgentLeaseSeconds, 60);
      expect(kMaxAgentLeaseSeconds, 7200);
    });
  });

  group('AgentRunStatus', () {
    test('roundtrips all seven statuses and classifies terminal/aborted', () {
      const expected = <AgentRunStatus, String>{
        AgentRunStatus.running: 'running',
        AgentRunStatus.completed: 'completed',
        AgentRunStatus.failed: 'failed',
        AgentRunStatus.released: 'released',
        AgentRunStatus.blocked: 'blocked',
        AgentRunStatus.expired: 'expired',
        AgentRunStatus.forceReleased: 'force_released',
      };

      expect(agentRunStatusValues, expected.values.toSet());
      for (final entry in expected.entries) {
        expect(entry.key.wireName, entry.value);
        expect(agentRunStatusFromWire(entry.value), entry.key);
        expect(agentRunStatusFromRead(' ${entry.value} '), entry.key);
      }

      expect(AgentRunStatus.running.isTerminal, isFalse);
      expect(AgentRunStatus.completed.isTerminal, isTrue);
      expect(AgentRunStatus.failed.isTerminal, isTrue);
      expect(AgentRunStatus.completed.isAborted, isFalse);
      expect(AgentRunStatus.failed.isAborted, isFalse);
      expect(AgentRunStatus.running.isAborted, isFalse);
      expect(AgentRunStatus.released.isAborted, isTrue);
      expect(AgentRunStatus.blocked.isAborted, isTrue);
      expect(AgentRunStatus.expired.isAborted, isTrue);
      expect(AgentRunStatus.forceReleased.isAborted, isTrue);
    });

    test('strict decoder rejects unknown/non-string; read decoder returns null', () {
      for (final bad in [null, 123, '', 'cancelled', 'RUNNING', 'forceReleased']) {
        expect(() => agentRunStatusFromWire(bad), throwsFormatException);
        expect(agentRunStatusFromRead(bad), isNull);
      }
    });
  });

  group('Lease and field validation', () {
    test('normalizeLeaseSecondsWire enforces default and 60..7200 range', () {
      expect(normalizeLeaseSecondsWire(null), 900);
      expect(normalizeLeaseSecondsWire(60), 60);
      expect(normalizeLeaseSecondsWire(900), 900);
      expect(normalizeLeaseSecondsWire(7200), 7200);

      for (final bad in [59, 0, -10, 7201, 14400, 900.0, '900', true]) {
        expect(
          () => normalizeLeaseSecondsWire(bad),
          throwsFormatException,
          reason: 'expected FormatException for $bad',
        );
      }
    });

    test('bounded text validators trim, collapse blanks, and enforce max length', () {
      expect(normalizeAgentNameWire(null), isNull);
      expect(normalizeAgentNameWire('   '), isNull);
      expect(normalizeAgentNameWire('  codex  '), 'codex');
      expect(normalizeAgentNameWire('a' * agentNameMaxLength), 'a' * agentNameMaxLength);
      expect(() => normalizeAgentNameWire('a' * (agentNameMaxLength + 1)), throwsFormatException);
      expect(() => normalizeAgentNameWire(42), throwsFormatException);
      expect(normalizeAgentNameRead('a' * (agentNameMaxLength + 1)), isNull);
      expect(normalizeAgentNameRead(42), isNull);

      expect(normalizeModelIdWire('  deepseek-slow '), 'deepseek-slow');
      expect(() => normalizeModelIdWire('m' * (modelIdMaxLength + 1)), throwsFormatException);
      expect(normalizeModelIdRead('m' * (modelIdMaxLength + 1)), isNull);

      expect(normalizeClaimTokenWire('  tok-123 '), 'tok-123');
      expect(() => normalizeClaimTokenWire('t' * (claimTokenMaxLength + 1)), throwsFormatException);
      expect(normalizeClaimTokenRead('t' * (claimTokenMaxLength + 1)), isNull);

      expect(normalizeOutcomeNotesWire('  done cleanly '), 'done cleanly');
      expect(
        () => normalizeOutcomeNotesWire('n' * (outcomeNotesMaxLength + 1)),
        throwsFormatException,
      );
      expect(normalizeOutcomeNotesRead('n' * (outcomeNotesMaxLength + 1)), isNull);
    });

    test('actualMinutes rejects zero, negative, non-finite, and non-numeric', () {
      expect(normalizeActualMinutesWire(null), isNull);
      expect(normalizeActualMinutesWire(12), 12.0);
      expect(normalizeActualMinutesWire(0.1), 0.1);
      for (final bad in [0, -0.5, double.nan, double.infinity, double.negativeInfinity, '5', false]) {
        expect(() => normalizeActualMinutesWire(bad), throwsFormatException);
        expect(normalizeActualMinutesRead(bad), isNull);
      }
      expect(normalizeActualMinutesRead(2.5), 2.5);
    });
  });

  group('computeAgentEfficiency', () {
    test('returns empty list for zero samples or only running samples', () {
      expect(computeAgentEfficiency(const []), isEmpty);
      expect(
        computeAgentEfficiency(const [
          AgentRunSample(
            agentName: 'codex',
            modelId: 'deepseek-slow',
            spaceId: 'dayspark',
            status: AgentRunStatus.running,
            effortMinutes: 30,
            actualMinutes: 10,
          ),
        ]),
        isEmpty,
      );
    });

    test('uses weighted ratio Σeffort ÷ Σactual so tiny tasks do not skew', () {
      // Unweighted average of (10/1=10.0 and 100/100=1.0) would be 5.5x.
      // Weighted ratio must be (10+100)/(1+100) = 110/101 ≈ 1.0891x.
      final groups = computeAgentEfficiency(const [
        AgentRunSample(
          agentName: 'codex',
          modelId: 'deepseek-slow',
          spaceId: 'dayspark',
          status: AgentRunStatus.completed,
          effortMinutes: 10,
          actualMinutes: 1,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: 'deepseek-slow',
          spaceId: 'dayspark',
          status: AgentRunStatus.completed,
          effortMinutes: 100,
          actualMinutes: 100,
        ),
      ]);

      expect(groups, hasLength(1));
      final g = groups.single;
      expect(g.efficiencySamples, 2);
      expect(g.totalEffortMinutes, 110);
      expect(g.totalActualMinutes, 101.0);
      expect(g.efficiency, closeTo(110 / 101, 1e-9));
      expect(g.avgActualMinutes, closeTo(50.5, 1e-9));
      expect(g.successRate, 1.0);
      expect(g.completionRate, 1.0);
      expect(g.confidence, AgentEfficiencyConfidence.low);
    });

    test('excludes missing effortMinutes from efficiency but keeps counts and avg actual', () {
      final groups = computeAgentEfficiency(const [
        AgentRunSample(
          agentName: 'codex',
          modelId: null,
          spaceId: 'dayspark',
          status: AgentRunStatus.completed,
          effortMinutes: 30,
          actualMinutes: 15,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: '   ',
          spaceId: 'dayspark',
          status: AgentRunStatus.completed,
          effortMinutes: null,
          actualMinutes: 45,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: 'unknown',
          spaceId: 'dayspark',
          status: AgentRunStatus.failed,
          actualMinutes: 10,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: null,
          spaceId: 'dayspark',
          status: AgentRunStatus.released,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: null,
          spaceId: 'dayspark',
          status: AgentRunStatus.expired,
        ),
      ]);

      expect(groups, hasLength(1));
      final g = groups.single;
      expect(g.modelId, 'unknown');
      expect(g.completed, 2);
      expect(g.failed, 1);
      expect(g.aborted, 2);
      expect(g.efficiencySamples, 1);
      expect(g.totalEffortMinutes, 30);
      expect(g.totalActualMinutes, 15.0);
      expect(g.efficiency, closeTo(2.0, 1e-9));
      expect(g.avgActualMinutes, closeTo(30.0, 1e-9)); // (15 + 45) / 2
      expect(g.successRate, closeTo(2 / 3, 1e-9)); // 2 / (2 + 1)
      expect(g.completionRate, closeTo(2 / 5, 1e-9)); // 2 / (2 + 1 + 2)
      expect(g.confidence, AgentEfficiencyConfidence.low);
    });

    test('assigns confidence tiers none / low / medium / high accurately', () {
      List<AgentRunSample> makeSamples(int count) => [
        for (var i = 0; i < count; i++)
          const AgentRunSample(
            agentName: 'a',
            modelId: 'm',
            spaceId: 'personal',
            status: AgentRunStatus.completed,
            effortMinutes: 20,
            actualMinutes: 10,
          ),
      ];

      // 0 efficiency samples (only failed run) -> none
      final noneGroup = computeAgentEfficiency(const [
        AgentRunSample(
          agentName: 'a',
          modelId: 'm',
          spaceId: 'personal',
          status: AgentRunStatus.failed,
        ),
      ]).single;
      expect(noneGroup.efficiency, isNull);
      expect(noneGroup.successRate, 0.0);
      expect(noneGroup.confidence, AgentEfficiencyConfidence.none);

      // 2 samples (< 3) -> low
      expect(
        computeAgentEfficiency(makeSamples(2)).single.confidence,
        AgentEfficiencyConfidence.low,
      );
      // 3 samples (>= 3, < 10) -> medium
      expect(
        computeAgentEfficiency(makeSamples(3)).single.confidence,
        AgentEfficiencyConfidence.medium,
      );
      // 9 samples (< 10) -> medium
      expect(
        computeAgentEfficiency(makeSamples(9)).single.confidence,
        AgentEfficiencyConfidence.medium,
      );
      // 10 samples (>= 10) -> high
      expect(
        computeAgentEfficiency(makeSamples(10)).single.confidence,
        AgentEfficiencyConfidence.high,
      );
    });

    test('filters by space, tag, agent, model, and UTC window', () {
      final t1 = DateTime.utc(2027, 1, 1);
      final t2 = DateTime.utc(2027, 1, 10);
      final t3 = DateTime.utc(2027, 1, 20);
      final samples = [
        AgentRunSample(
          agentName: 'codex',
          modelId: 'deepseek-slow',
          spaceId: 'dayspark',
          tags: const ['backend'],
          status: AgentRunStatus.completed,
          effortMinutes: 30,
          actualMinutes: 15,
          endedAt: t1,
        ),
        AgentRunSample(
          agentName: 'codex',
          modelId: 'deepseek-slow',
          spaceId: 'dayspark',
          tags: const ['backend'],
          status: AgentRunStatus.completed,
          effortMinutes: 40,
          actualMinutes: 20,
          endedAt: t2,
        ),
        AgentRunSample(
          agentName: 'claude',
          modelId: 'gemini-helium',
          spaceId: 'other',
          tags: const ['ui'],
          status: AgentRunStatus.completed,
          effortMinutes: 20,
          actualMinutes: 20,
          endedAt: t3,
        ),
      ];

      final filtered = computeAgentEfficiency(
        samples,
        spaceId: 'dayspark',
        tag: 'backend',
        since: DateTime.utc(2027, 1, 5),
        until: DateTime.utc(2027, 1, 15),
      );
      expect(filtered, hasLength(1));
      expect(filtered.single.completed, 1);
      expect(filtered.single.totalEffortMinutes, 40);

      final allSpaces = computeAgentEfficiency(samples, spaceId: 'all');
      expect(allSpaces, hasLength(2));
    });
  });

  group('recommendAgentForTask', () {
    List<AgentRunSample> repeatSample({
      required int count,
      required String agentName,
      required String modelId,
      required String spaceId,
      List<String> tags = const [],
      int effort = 30,
      double actual = 15,
      AgentRunStatus status = AgentRunStatus.completed,
    }) => [
      for (var i = 0; i < count; i++)
        AgentRunSample(
          agentName: agentName,
          modelId: modelId,
          spaceId: spaceId,
          tags: tags,
          status: status,
          effortMinutes: effort,
          actualMinutes: actual,
        ),
    ];

    test('returns null when no group reaches minSamples at any tier', () {
      final samples = [
        ...repeatSample(
          count: 2,
          agentName: 'codex',
          modelId: 'deepseek-slow',
          spaceId: 'dayspark',
          tags: const ['backend'],
        ),
        ...repeatSample(
          count: 2,
          agentName: 'claude',
          modelId: 'gemini-helium',
          spaceId: 'other',
          tags: const ['ui'],
        ),
      ];

      expect(
        recommendAgentForTask(
          samples,
          spaceId: 'dayspark',
          tags: const ['backend'],
          minSamples: 3,
        ),
        isNull,
      );
    });

    test('prefers space_and_tag over space and global, then falls back', () {
      final samples = [
        // Fastest globally, but wrong space
        ...repeatSample(
          count: 4,
          agentName: 'global-fast',
          modelId: 'm-global',
          spaceId: 'other',
          tags: const ['backend'],
          effort: 60,
          actual: 10,
        ),
        // Second fastest in same space, different tag
        ...repeatSample(
          count: 3,
          agentName: 'space-fast',
          modelId: 'm-space',
          spaceId: 'dayspark',
          tags: const ['ui'],
          effort: 45,
          actual: 15,
        ),
        // Matches space + tag with modest efficiency
        ...repeatSample(
          count: 3,
          agentName: 'tag-specialist',
          modelId: 'm-tag',
          spaceId: 'dayspark',
          tags: const ['backend', 'sync'],
          effort: 30,
          actual: 20,
        ),
      ];

      // Tier 1: space_and_tag
      final tier1 = recommendAgentForTask(
        samples,
        spaceId: 'dayspark',
        tags: const ['backend'],
      );
      expect(tier1, isNotNull);
      expect(tier1!.matchLevel, 'space_and_tag');
      expect(tier1.agentName, 'tag-specialist');
      expect(tier1.modelId, 'm-tag');
      expect(tier1.score, closeTo(1.5 * 1.0, 1e-9));
      expect(tier1.reason, contains("tag 'backend'"));

      // Tier 2: space (no matching tag meets minSamples)
      final tier2 = recommendAgentForTask(
        samples,
        spaceId: 'dayspark',
        tags: const ['docs'],
      );
      expect(tier2, isNotNull);
      expect(tier2!.matchLevel, 'space');
      expect(tier2.agentName, 'space-fast');

      // Tier 3: global (space has no eligible samples)
      final tier3 = recommendAgentForTask(
        samples,
        spaceId: 'brand-new-space',
        tags: const ['docs'],
      );
      expect(tier3, isNotNull);
      expect(tier3!.matchLevel, 'global');
      expect(tier3.agentName, 'global-fast');
    });

    test('ranks candidates by efficiency * (0.5 + 0.5 * successRate)', () {
      final samples = [
        // Higher raw efficiency (2.0x) but poor success rate (3/6 = 0.5)
        // score = 2.0 * (0.5 + 0.25) = 1.5
        ...repeatSample(
          count: 3,
          agentName: 'fast-flaky',
          modelId: 'm1',
          spaceId: 'dayspark',
          effort: 40,
          actual: 20,
        ),
        ...repeatSample(
          count: 3,
          agentName: 'fast-flaky',
          modelId: 'm1',
          spaceId: 'dayspark',
          status: AgentRunStatus.failed,
        ),
        // Slightly lower efficiency (1.8x) with 100% success rate
        // score = 1.8 * 1.0 = 1.8
        ...repeatSample(
          count: 3,
          agentName: 'steady',
          modelId: 'm2',
          spaceId: 'dayspark',
          effort: 36,
          actual: 20,
        ),
      ];

      final rec = recommendAgentForTask(samples, spaceId: 'dayspark');
      expect(rec, isNotNull);
      expect(rec!.agentName, 'steady');
      expect(rec.score, closeTo(1.8, 1e-9));
      expect(rec.toJson(taskId: 't-1'), {
        'task_id': 't-1',
        'match_level': 'space',
        'agent_name': 'steady',
        'model_id': 'm2',
        'score': closeTo(1.8, 1e-9),
        'efficiency': closeTo(1.8, 1e-9),
        'success_rate': 1.0,
        'efficiency_samples': 3,
        'confidence': 'medium',
        'reason': "matched 3 samples in space 'dayspark'",
      });
    });
  });
}
