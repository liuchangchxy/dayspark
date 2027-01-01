import 'dart:convert';

import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/todo_stats.dart';
import 'database_provider.dart';

/// Query key for [agentEfficiencyProvider].
typedef AgentEfficiencyQuery = ({
  TodoStatsPeriod period,
  DateTime day,
  String? spaceId,
});

/// Inclusive UTC-compatible window matching [TodoStatsService] period bounds
/// for a civil [day] and [period].
({DateTime since, DateTime until}) agentEfficiencyBounds(
  DateTime day,
  TodoStatsPeriod period,
) {
  final civil = DateTime(day.year, day.month, day.day);
  final DateTime start;
  final DateTime exclusiveEnd;
  switch (period) {
    case TodoStatsPeriod.day:
      start = civil;
      exclusiveEnd = DateTime(civil.year, civil.month, civil.day + 1);
    case TodoStatsPeriod.week:
      start = DateTime(
        civil.year,
        civil.month,
        civil.day - (civil.weekday - 1),
      );
      exclusiveEnd = DateTime(start.year, start.month, start.day + 7);
    case TodoStatsPeriod.month:
      start = DateTime(civil.year, civil.month);
      exclusiveEnd = DateTime(civil.year, civil.month + 1);
  }
  return (
    since: start,
    until: exclusiveEnd.subtract(const Duration(microseconds: 1)),
  );
}

List<String> _decodeTags(String raw) {
  if (raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    return [
      for (final item in decoded)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ];
  } on FormatException {
    return const [];
  }
}

/// Live local aggregation of `agent_runs` grouped by `(agentName, modelId)`.
///
/// Reuses [computeAgentEfficiency] from `dayspark_contracts` so the client
/// review screen and the server MCP `get_agent_efficiency` tool share one
/// formula.
final agentEfficiencyProvider = StreamProvider.autoDispose
    .family<List<AgentEfficiencyGroup>, AgentEfficiencyQuery>((ref, query) {
      final db = ref.watch(databaseProvider);
      final bounds = agentEfficiencyBounds(query.day, query.period);
      return db.select(db.agentRuns).watch().map((rows) {
        final samples = <AgentRunSample>[];
        for (final row in rows) {
          final status = agentRunStatusFromRead(row.status);
          if (status == null) continue;
          samples.add(
            AgentRunSample(
              agentName: row.agentName,
              modelId: row.modelId,
              spaceId: row.spaceId,
              tags: _decodeTags(row.tagsJson),
              status: status,
              effortMinutes: row.effortMinutesSnapshot,
              actualMinutes: row.actualMinutes,
              startedAt: row.startedAt,
              endedAt: row.endedAt,
            ),
          );
        }
        return computeAgentEfficiency(
          samples,
          spaceId: query.spaceId,
          since: bounds.since,
          until: bounds.until,
        );
      });
    });
