/// Shared protocol constants, validation helpers, and pure efficiency
/// aggregation for Agent polling dispatch (Phase 1) and Model × Agent
/// efficiency evaluation (Phase 2).
///
/// Both the self-hosted server and the Flutter client consume these rules so
/// lease validation, status wire names, error codes, and efficiency math never
/// drift between endpoints.
library;

/// Default lease duration in seconds when `lease_seconds` is omitted (15 min).
const int kDefaultAgentLeaseSeconds = 900;

/// Minimum allowed lease duration in seconds (1 min).
const int kMinAgentLeaseSeconds = 60;

/// Maximum allowed lease duration in seconds (2 h).
const int kMaxAgentLeaseSeconds = 7200;

/// Upper bounds for lease and execution-history text fields.
const int agentNameMaxLength = 100;
const int modelIdMaxLength = 120;
const int claimTokenMaxLength = 128;
const int outcomeNotesMaxLength = 1000;

/// Default minimum efficiency sample count required for non-low confidence and
/// recommendation eligibility.
const int kDefaultEfficiencyMinSamples = 3;

/// Minimum efficiency sample count required for `high` confidence.
const int kHighConfidenceMinSamples = 10;

/// Grouping label used when a run has no recorded `modelId`.
const String kUnknownModelId = 'unknown';

/// MCP error codes for lease concurrency and token verification.
const String mcpCodeClaimConflict = 'CLAIM_CONFLICT';
const String mcpCodeClaimInvalidToken = 'CLAIM_INVALID_TOKEN';
const String mcpCodeClaimExpired = 'CLAIM_EXPIRED';

/// Todo payload keys gated by `SyncCapability.agentDispatchV1`.
const Set<String> todoAgentLeaseFields = {
  'claimedByAgent',
  'claimedByModel',
  'claimToken',
  'claimedAt',
  'claimExpiresAt',
};

/// Lifecycle state of an `agent_run` record.
enum AgentRunStatus {
  running,
  completed,
  failed,
  released,
  blocked,
  expired,
  forceReleased,
}

extension AgentRunStatusWireName on AgentRunStatus {
  String get wireName => switch (this) {
    AgentRunStatus.running => 'running',
    AgentRunStatus.completed => 'completed',
    AgentRunStatus.failed => 'failed',
    AgentRunStatus.released => 'released',
    AgentRunStatus.blocked => 'blocked',
    AgentRunStatus.expired => 'expired',
    AgentRunStatus.forceReleased => 'force_released',
  };

  /// Whether this status ends the lease and may not transition back to running.
  bool get isTerminal => this != AgentRunStatus.running;

  /// Whether this run ended without completing or explicitly failing.
  bool get isAborted => switch (this) {
    AgentRunStatus.released ||
    AgentRunStatus.blocked ||
    AgentRunStatus.expired ||
    AgentRunStatus.forceReleased => true,
    AgentRunStatus.running ||
    AgentRunStatus.completed ||
    AgentRunStatus.failed => false,
  };
}

/// All canonical wire values for [AgentRunStatus].
const Set<String> agentRunStatusValues = {
  'running',
  'completed',
  'failed',
  'released',
  'blocked',
  'expired',
  'force_released',
};

/// Strict wire decoder for [AgentRunStatus]. Throws [FormatException] on any
/// non-string or unknown token.
AgentRunStatus agentRunStatusFromWire(Object? value, [String field = 'status']) {
  if (value is! String) {
    throw FormatException('invalid $field value: $value');
  }
  return switch (value) {
    'running' => AgentRunStatus.running,
    'completed' => AgentRunStatus.completed,
    'failed' => AgentRunStatus.failed,
    'released' => AgentRunStatus.released,
    'blocked' => AgentRunStatus.blocked,
    'expired' => AgentRunStatus.expired,
    'force_released' => AgentRunStatus.forceReleased,
    _ => throw FormatException('invalid $field value: $value'),
  };
}

/// Lenient reader for [AgentRunStatus]; returns `null` for malformed or
/// unknown values.
AgentRunStatus? agentRunStatusFromRead(Object? value) {
  if (value is! String) return null;
  return switch (value.trim()) {
    'running' => AgentRunStatus.running,
    'completed' => AgentRunStatus.completed,
    'failed' => AgentRunStatus.failed,
    'released' => AgentRunStatus.released,
    'blocked' => AgentRunStatus.blocked,
    'expired' => AgentRunStatus.expired,
    'force_released' => AgentRunStatus.forceReleased,
    _ => null,
  };
}

/// Strict validation for `lease_seconds`. `null` resolves to
/// [kDefaultAgentLeaseSeconds]; non-integers or out-of-range values throw
/// [FormatException].
int normalizeLeaseSecondsWire(Object? raw) {
  if (raw == null) return kDefaultAgentLeaseSeconds;
  if (raw is! int) {
    throw const FormatException('invalid leaseSeconds: expected integer');
  }
  if (raw < kMinAgentLeaseSeconds || raw > kMaxAgentLeaseSeconds) {
    throw FormatException(
      'invalid leaseSeconds: must be in $kMinAgentLeaseSeconds..$kMaxAgentLeaseSeconds',
    );
  }
  return raw;
}

String? _normalizeBoundedStringWire(Object? raw, String field, int maxLength) {
  if (raw == null) return null;
  if (raw is! String) {
    throw FormatException('invalid $field');
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > maxLength) {
    throw FormatException('invalid $field: exceeds $maxLength characters');
  }
  return trimmed;
}

String? _normalizeBoundedStringRead(Object? raw, int maxLength) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.length > maxLength) return null;
  return trimmed;
}

/// Strict wire normalization for an Agent name (1–[agentNameMaxLength] chars
/// after trim). `null` or blank returns `null`.
String? normalizeAgentNameWire(Object? raw) =>
    _normalizeBoundedStringWire(raw, 'agentName', agentNameMaxLength);

/// Lenient read normalization for an Agent name.
String? normalizeAgentNameRead(Object? raw) =>
    _normalizeBoundedStringRead(raw, agentNameMaxLength);

/// Strict wire normalization for a model identifier (1–[modelIdMaxLength]
/// chars after trim). `null` or blank returns `null`.
String? normalizeModelIdWire(Object? raw) =>
    _normalizeBoundedStringWire(raw, 'modelId', modelIdMaxLength);

/// Lenient read normalization for a model identifier.
String? normalizeModelIdRead(Object? raw) =>
    _normalizeBoundedStringRead(raw, modelIdMaxLength);

/// Strict wire normalization for a lease claim token
/// (1–[claimTokenMaxLength] chars after trim). `null` or blank returns `null`.
String? normalizeClaimTokenWire(Object? raw) =>
    _normalizeBoundedStringWire(raw, 'claimToken', claimTokenMaxLength);

/// Lenient read normalization for a lease claim token.
String? normalizeClaimTokenRead(Object? raw) =>
    _normalizeBoundedStringRead(raw, claimTokenMaxLength);

/// Strict wire normalization for outcome notes (1–[outcomeNotesMaxLength] chars
/// after trim). `null` or blank returns `null`.
String? normalizeOutcomeNotesWire(Object? raw) =>
    _normalizeBoundedStringWire(raw, 'outcomeNotes', outcomeNotesMaxLength);

/// Lenient read normalization for outcome notes.
String? normalizeOutcomeNotesRead(Object? raw) =>
    _normalizeBoundedStringRead(raw, outcomeNotesMaxLength);

/// Strict wire normalization for `actual_minutes`: `null` or a finite positive
/// number. Rejects zero, negative values, NaN, Infinity, and non-numbers.
double? normalizeActualMinutesWire(Object? raw) {
  if (raw == null) return null;
  if (raw is! num) {
    throw const FormatException('invalid actualMinutes');
  }
  final value = raw.toDouble();
  if (!value.isFinite || value <= 0) {
    throw const FormatException('invalid actualMinutes');
  }
  return value;
}

/// Lenient read normalization for `actual_minutes`.
double? normalizeActualMinutesRead(Object? raw) {
  if (raw is! num) return null;
  final value = raw.toDouble();
  if (!value.isFinite || value <= 0) return null;
  return value;
}

/// Confidence tier for an [AgentEfficiencyGroup].
enum AgentEfficiencyConfidence { none, low, medium, high }

extension AgentEfficiencyConfidenceWireName on AgentEfficiencyConfidence {
  String get wireName => switch (this) {
    AgentEfficiencyConfidence.none => 'none',
    AgentEfficiencyConfidence.low => 'low',
    AgentEfficiencyConfidence.medium => 'medium',
    AgentEfficiencyConfidence.high => 'high',
  };
}

/// Minimal read model for computing Model × Agent efficiency metrics.
class AgentRunSample {
  const AgentRunSample({
    required this.agentName,
    this.modelId,
    required this.spaceId,
    this.tags = const [],
    required this.status,
    this.effortMinutes,
    this.actualMinutes,
    this.startedAt,
    this.endedAt,
  });

  final String agentName;
  final String? modelId;
  final String spaceId;
  final List<String> tags;
  final AgentRunStatus status;
  final int? effortMinutes;
  final double? actualMinutes;
  final DateTime? startedAt;
  final DateTime? endedAt;
}

/// Aggregated efficiency metrics for one `(agentName, modelId)` pair.
class AgentEfficiencyGroup {
  const AgentEfficiencyGroup({
    required this.agentName,
    required this.modelId,
    required this.completed,
    required this.failed,
    required this.aborted,
    required this.efficiencySamples,
    required this.efficiency,
    required this.successRate,
    required this.completionRate,
    required this.avgActualMinutes,
    required this.totalEffortMinutes,
    required this.totalActualMinutes,
    required this.confidence,
  });

  final String agentName;
  final String modelId;
  final int completed;
  final int failed;
  final int aborted;
  final int efficiencySamples;

  /// Weighted ratio `ΣeffortMinutes / ΣactualMinutes` across valid completed
  /// samples (`effortMinutes > 0 && actualMinutes > 0`). `null` when
  /// [efficiencySamples] is `0`.
  final double? efficiency;

  /// `completed / (completed + failed)`, or `null` when both are zero.
  final double? successRate;

  /// `completed / (completed + failed + aborted)`, or `null` when no runs have
  /// finished.
  final double? completionRate;

  /// Mean of valid `actualMinutes > 0` across completed runs (including runs
  /// without `effortMinutes`), or `null` when none exist.
  final double? avgActualMinutes;

  /// Sum of `effortMinutes` over [efficiencySamples] only.
  final int totalEffortMinutes;

  /// Sum of `actualMinutes` over [efficiencySamples] only.
  final double totalActualMinutes;

  final AgentEfficiencyConfidence confidence;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'agent_name': agentName,
    'model_id': modelId,
    'completed': completed,
    'failed': failed,
    'aborted': aborted,
    'efficiency_samples': efficiencySamples,
    'efficiency': efficiency,
    'success_rate': successRate,
    'completion_rate': completionRate,
    'avg_actual_minutes': avgActualMinutes,
    'total_effort_minutes': totalEffortMinutes,
    'total_actual_minutes': totalActualMinutes,
    'confidence': confidence.wireName,
  };
}

/// Recommendation produced by [recommendAgentForTask].
class AgentRecommendation {
  const AgentRecommendation({
    required this.matchLevel,
    required this.agentName,
    required this.modelId,
    required this.score,
    required this.efficiency,
    required this.successRate,
    required this.efficiencySamples,
    required this.confidence,
    required this.reason,
  });

  /// One of `'space_and_tag'`, `'space'`, or `'global'`.
  final String matchLevel;
  final String agentName;
  final String modelId;

  /// `efficiency * (0.5 + 0.5 * successRate)`.
  final double score;
  final double efficiency;
  final double successRate;
  final int efficiencySamples;
  final AgentEfficiencyConfidence confidence;
  final String reason;

  Map<String, dynamic> toJson({String? taskId}) => <String, dynamic>{
    if (taskId != null) 'task_id': taskId,
    'match_level': matchLevel,
    'agent_name': agentName,
    'model_id': modelId,
    'score': score,
    'efficiency': efficiency,
    'success_rate': successRate,
    'efficiency_samples': efficiencySamples,
    'confidence': confidence.wireName,
    'reason': reason,
  };
}

String _groupModelId(String? modelId) {
  final trimmed = modelId?.trim();
  return (trimmed == null || trimmed.isEmpty) ? kUnknownModelId : trimmed;
}

Set<String> _normalizedTags(Iterable<String> tags) => {
  for (final t in tags)
    if (t.trim().isNotEmpty) t.trim(),
};

bool _inWindow(AgentRunSample sample, DateTime? since, DateTime? until) {
  if (since == null && until == null) return true;
  final ts = sample.endedAt ?? sample.startedAt;
  if (ts == null) return false;
  final utc = ts.toUtc();
  if (since != null && utc.isBefore(since.toUtc())) return false;
  if (until != null && utc.isAfter(until.toUtc())) return false;
  return true;
}

AgentEfficiencyConfidence _confidenceFor(int sampleCount, int minSamples) {
  if (sampleCount == 0) return AgentEfficiencyConfidence.none;
  if (sampleCount < minSamples) return AgentEfficiencyConfidence.low;
  if (sampleCount < kHighConfidenceMinSamples) {
    return AgentEfficiencyConfidence.medium;
  }
  return AgentEfficiencyConfidence.high;
}

class _GroupAccumulator {
  _GroupAccumulator(this.agentName, this.modelId);

  final String agentName;
  final String modelId;
  int completed = 0;
  int failed = 0;
  int aborted = 0;
  int efficiencySamples = 0;
  int totalEffortMinutes = 0;
  double totalActualMinutes = 0;
  int completedActualSamples = 0;
  double completedActualSum = 0;

  void add(AgentRunSample sample) {
    if (sample.status == AgentRunStatus.completed) {
      completed++;
      final actual = sample.actualMinutes;
      final hasValidActual = actual != null && actual.isFinite && actual > 0;
      if (hasValidActual) {
        completedActualSamples++;
        completedActualSum += actual;
      }
      final effort = sample.effortMinutes;
      if (hasValidActual && effort != null && effort > 0) {
        efficiencySamples++;
        totalEffortMinutes += effort;
        totalActualMinutes += actual;
      }
    } else if (sample.status == AgentRunStatus.failed) {
      failed++;
    } else if (sample.status.isAborted) {
      aborted++;
    }
  }

  AgentEfficiencyGroup build(int minSamples) {
    final efficiency = (efficiencySamples > 0 && totalActualMinutes > 0)
        ? totalEffortMinutes / totalActualMinutes
        : null;
    final outcomeTotal = completed + failed;
    final successRate = outcomeTotal > 0 ? completed / outcomeTotal : null;
    final totalFinished = outcomeTotal + aborted;
    final completionRate = totalFinished > 0 ? completed / totalFinished : null;
    final avgActualMinutes = completedActualSamples > 0
        ? completedActualSum / completedActualSamples
        : null;

    return AgentEfficiencyGroup(
      agentName: agentName,
      modelId: modelId,
      completed: completed,
      failed: failed,
      aborted: aborted,
      efficiencySamples: efficiencySamples,
      efficiency: efficiency,
      successRate: successRate,
      completionRate: completionRate,
      avgActualMinutes: avgActualMinutes,
      totalEffortMinutes: totalEffortMinutes,
      totalActualMinutes: totalActualMinutes,
      confidence: _confidenceFor(efficiencySamples, minSamples),
    );
  }
}

/// Aggregates finished [AgentRunSample] rows by `(agentName, modelId)`.
///
/// Running samples are excluded from finished counters. Completed runs lacking
/// a positive `effortMinutes` still contribute to [AgentEfficiencyGroup.completed],
/// [AgentEfficiencyGroup.successRate], [AgentEfficiencyGroup.completionRate], and
/// [AgentEfficiencyGroup.avgActualMinutes], but are excluded from the weighted
/// efficiency ratio `ΣeffortMinutes / ΣactualMinutes`.
List<AgentEfficiencyGroup> computeAgentEfficiency(
  Iterable<AgentRunSample> samples, {
  String? spaceId,
  String? tag,
  String? agentName,
  String? modelId,
  DateTime? since,
  DateTime? until,
  int minSamples = kDefaultEfficiencyMinSamples,
}) {
  final effectiveMinSamples = minSamples < 1 ? 1 : minSamples;
  final spaceFilter = spaceId?.trim();
  final filterSpace =
      spaceFilter != null && spaceFilter.isNotEmpty && spaceFilter != 'all'
      ? spaceFilter
      : null;
  final tagFilter = tag?.trim();
  final filterTag = tagFilter != null && tagFilter.isNotEmpty
      ? tagFilter
      : null;
  final agentFilter = agentName?.trim();
  final filterAgent = agentFilter != null && agentFilter.isNotEmpty
      ? agentFilter
      : null;
  final modelFilter = modelId?.trim();
  final filterModel = modelFilter != null && modelFilter.isNotEmpty
      ? modelFilter
      : null;

  final buckets = <(String, String), _GroupAccumulator>{};
  for (final sample in samples) {
    if (sample.status == AgentRunStatus.running) continue;
    if (!_inWindow(sample, since, until)) continue;
    if (filterSpace != null && sample.spaceId != filterSpace) continue;
    if (filterTag != null && !_normalizedTags(sample.tags).contains(filterTag)) {
      continue;
    }
    final normalizedAgent = sample.agentName.trim();
    if (filterAgent != null && normalizedAgent != filterAgent) continue;
    final normalizedModel = _groupModelId(sample.modelId);
    if (filterModel != null && normalizedModel != filterModel) continue;

    final key = (normalizedAgent, normalizedModel);
    final acc = buckets.putIfAbsent(
      key,
      () => _GroupAccumulator(normalizedAgent, normalizedModel),
    );
    acc.add(sample);
  }

  final groups = [
    for (final acc in buckets.values) acc.build(effectiveMinSamples),
  ];
  groups.sort((a, b) {
    final aHasEff = a.efficiency != null;
    final bHasEff = b.efficiency != null;
    if (aHasEff != bHasEff) return aHasEff ? -1 : 1;
    if (aHasEff && bHasEff) {
      final effCmp = b.efficiency!.compareTo(a.efficiency!);
      if (effCmp != 0) return effCmp;
    }
    final sampleCmp = b.efficiencySamples.compareTo(a.efficiencySamples);
    if (sampleCmp != 0) return sampleCmp;
    final completedCmp = b.completed.compareTo(a.completed);
    if (completedCmp != 0) return completedCmp;
    final agentCmp = a.agentName.compareTo(b.agentName);
    if (agentCmp != 0) return agentCmp;
    return a.modelId.compareTo(b.modelId);
  });
  return groups;
}

/// Recommends the best `(agentName, modelId)` pair for a task using tiered
/// fallback: `(spaceId + overlapping tags)` → `spaceId` → `global`.
///
/// Only groups with `efficiencySamples >= minSamples` are eligible. Ranked by
/// `efficiency * (0.5 + 0.5 * successRate)` descending. Returns `null` when no
/// group meets [minSamples] at any tier — never fabricates a score.
///
/// Callers that wish to exclude reserved channel tags (such as `agentTagName`)
/// from overlap matching should strip them before passing [tags].
AgentRecommendation? recommendAgentForTask(
  Iterable<AgentRunSample> samples, {
  required String spaceId,
  Iterable<String> tags = const [],
  DateTime? since,
  DateTime? until,
  int minSamples = kDefaultEfficiencyMinSamples,
}) {
  final effectiveMinSamples = minSamples < 1 ? 1 : minSamples;
  final targetSpace = spaceId.trim();
  final targetTags = _normalizedTags(tags);
  final windowed = [
    for (final s in samples)
      if (s.status != AgentRunStatus.running && _inWindow(s, since, until)) s,
  ];

  AgentRecommendation? pickBest(
    Iterable<AgentRunSample> pool,
    String matchLevel,
    String Function(AgentEfficiencyGroup best) describeReason,
  ) {
    final groups = computeAgentEfficiency(
      pool,
      minSamples: effectiveMinSamples,
    );
    AgentEfficiencyGroup? best;
    var bestScore = -1.0;
    for (final group in groups) {
      if (group.efficiencySamples < effectiveMinSamples) continue;
      final eff = group.efficiency;
      final sr = group.successRate;
      if (eff == null || sr == null) continue;
      final score = eff * (0.5 + 0.5 * sr);
      if (best == null ||
          score > bestScore ||
          (score == bestScore &&
              (group.efficiencySamples > best.efficiencySamples ||
                  (group.efficiencySamples == best.efficiencySamples &&
                      (sr > (best.successRate ?? 0) ||
                          (sr == (best.successRate ?? 0) &&
                              (group.agentName.compareTo(best.agentName) < 0 ||
                                  (group.agentName == best.agentName &&
                                      group.modelId.compareTo(best.modelId) <
                                          0)))))))) {
        best = group;
        bestScore = score;
      }
    }
    if (best == null) return null;
    return AgentRecommendation(
      matchLevel: matchLevel,
      agentName: best.agentName,
      modelId: best.modelId,
      score: bestScore,
      efficiency: best.efficiency!,
      successRate: best.successRate!,
      efficiencySamples: best.efficiencySamples,
      confidence: best.confidence,
      reason: describeReason(best),
    );
  }

  if (targetSpace.isNotEmpty && targetTags.isNotEmpty) {
    final spaceAndTagPool = <AgentRunSample>[];
    final overlappingByGroup = <(String, String), Set<String>>{};
    for (final s in windowed) {
      if (s.spaceId != targetSpace) continue;
      final overlap = _normalizedTags(s.tags).intersection(targetTags);
      if (overlap.isEmpty) continue;
      spaceAndTagPool.add(s);
      overlappingByGroup
          .putIfAbsent(
            (s.agentName.trim(), _groupModelId(s.modelId)),
            () => <String>{},
          )
          .addAll(overlap);
    }
    final rec = pickBest(spaceAndTagPool, 'space_and_tag', (best) {
      final matchedTags =
          (overlappingByGroup[(best.agentName, best.modelId)] ?? const {})
              .toList()
            ..sort();
      final tagLabel = matchedTags.length == 1
          ? "tag '${matchedTags.first}'"
          : "tags ${matchedTags.map((t) => "'$t'").join(', ')}";
      return "matched ${best.efficiencySamples} samples in space '$targetSpace' with $tagLabel";
    });
    if (rec != null) return rec;
  }

  if (targetSpace.isNotEmpty) {
    final spacePool = windowed.where((s) => s.spaceId == targetSpace);
    final rec = pickBest(
      spacePool,
      'space',
      (best) =>
          "matched ${best.efficiencySamples} samples in space '$targetSpace'",
    );
    if (rec != null) return rec;
  }

  return pickBest(
    windowed,
    'global',
    (best) => 'matched ${best.efficiencySamples} samples globally',
  );
}
