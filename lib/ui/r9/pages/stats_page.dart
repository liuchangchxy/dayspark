import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/agent_efficiency_provider.dart';
import '../../../domain/providers/spaces_provider.dart';
import '../../../domain/providers/todo_stats_provider.dart';
import '../../../domain/services/todo_stats.dart';
import '../../../l10n/r9_stats_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../format.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';

/// Local review page: day/week/month completion, completion rate, and the
/// overdue/backlog trend. Everything is aggregated from the local database.
class R9StatsPage extends ConsumerStatefulWidget {
  const R9StatsPage({super.key, this.embedded = false});

  /// True when rendered inside the desktop Settings right pane, where the
  /// Settings column already owns navigation and back.
  final bool embedded;

  @override
  ConsumerState<R9StatsPage> createState() => _R9StatsPageState();
}

class _R9StatsPageState extends ConsumerState<R9StatsPage> {
  final _scroll = ScrollController();
  TodoStatsPeriod _period = TodoStatsPeriod.day;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final s = R9StatsStrings(Localizations.localeOf(context));
    final today = r9Day(ref.watch(r9ClockProvider));
    final async = ref.watch(todoStatsProvider((period: _period, day: today)));
    final report = async.valueOrNull;

    final back = R9IconButton(
      icon: Icons.arrow_back,
      iconSize: 18,
      tooltip: r9s.back,
      onPressed: () => ref.read(r9WorkspaceProvider.notifier).closeOverlay(),
    );
    final title = Text(
      s.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: desktop ? TextAlign.start : TextAlign.center,
      style: desktop
          ? R9Type.meta.copyWith(fontSize: 12.5, color: ds.muted)
          : R9Type.rowTitle.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ds.ink,
            ),
    );

    final body = Scrollbar(
      controller: _scroll,
      child: ListView(
        controller: _scroll,
        padding: EdgeInsets.fromLTRB(
          desktop ? 30 : 16,
          desktop ? 18 : 12,
          desktop ? 30 : 16,
          28,
        ),
        children: [
          Align(
            alignment: widget.embedded
                ? Alignment.topLeft
                : Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.embedded && desktop) ...[
                    Text(
                      s.title,
                      style: R9Type.sectionTitle.copyWith(
                        fontSize: 23,
                        color: ds.ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final (period, label) in [
                        (TodoStatsPeriod.day, s.periodDay),
                        (TodoStatsPeriod.week, s.periodWeek),
                        (TodoStatsPeriod.month, s.periodMonth),
                      ])
                        R9Chip(
                          key: ValueKey('stats:period:${period.name}'),
                          label: label,
                          selected: _period == period,
                          onTap: () => setState(() => _period = period),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (async.hasError && report == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        s.loadFailed,
                        style: R9Type.meta.copyWith(color: ds.danger),
                      ),
                    )
                  else if (report == null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24),
                      child: Text(
                        s.loading,
                        style: R9Type.meta.copyWith(color: ds.muted),
                      ),
                    )
                  else ...[
                    _SummaryGrid(report: report, s: s),
                    const SizedBox(height: 18),
                    _TrendSection(
                      title: switch (_period) {
                        TodoStatsPeriod.day => s.completionTrendDay,
                        TodoStatsPeriod.week => s.completionTrendWeek,
                        TodoStatsPeriod.month => s.completionTrendMonth,
                      },
                      items: [
                        for (final bucket in report.completionTrend)
                          (
                            _bucketLabel(bucket.start, bucket.end, _period),
                            bucket.completed,
                          ),
                      ],
                      color: ds.primary,
                    ),
                    const SizedBox(height: 18),
                    _OverdueSection(report: report, s: s),
                    const SizedBox(height: 18),
                    _AgentEfficiencySection(
                      period: _period,
                      day: today,
                      s: s,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      s.localNote,
                      style: R9Type.micro.copyWith(
                        color: ds.faint,
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (widget.embedded && desktop) return body;

    return Column(
      children: [
        Container(
          height: desktop ? 50 : 52,
          padding: EdgeInsets.symmetric(horizontal: desktop ? 18 : 8),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: ds.line)),
          ),
          child: desktop
              ? Row(
                  children: [
                    back,
                    const SizedBox(width: 10),
                    Expanded(child: title),
                  ],
                )
              : Row(
                  children: [
                    back,
                    Expanded(child: Center(child: title)),
                    const SizedBox(width: 40),
                  ],
                ),
        ),
        Expanded(child: body),
      ],
    );
  }

  String _bucketLabel(DateTime start, DateTime end, TodoStatsPeriod period) {
    String two(int value) => value.toString().padLeft(2, '0');
    switch (period) {
      case TodoStatsPeriod.day:
        return '${two(start.month)}-${two(start.day)}';
      case TodoStatsPeriod.week:
        return '${two(start.month)}-${two(start.day)}';
      case TodoStatsPeriod.month:
        return '${start.year}-${two(start.month)}';
    }
  }
}

class _SummaryGrid extends StatelessWidget {
  const _SummaryGrid({required this.report, required this.s});

  final TodoStatsReport report;
  final R9StatsStrings s;

  @override
  Widget build(BuildContext context) {
    final latest = report.overdueTrend.isEmpty
        ? null
        : report.overdueTrend.last;
    final rate = report.completionRate;
    final cards = [
      _StatCard(
        key: const ValueKey('stats:completed'),
        title: s.completedTitle,
        value: s.count(report.completed),
        detail: s.completedDetail(
          report.completedTodos,
          report.completedOccurrences,
        ),
      ),
      _StatCard(
        key: const ValueKey('stats:due'),
        title: s.dueTitle,
        value: '${report.dueCompleted}/${report.dueTotal}',
        detail: s.dueDetail(report.dueCompleted, report.dueTotal),
      ),
      _StatCard(
        key: const ValueKey('stats:rate'),
        title: s.rateTitle,
        value: rate == null ? '—' : '${(rate * 100).round()}%',
        detail: rate == null
            ? s.noDue
            : s.dueDetail(report.dueCompleted, report.dueTotal),
      ),
      _StatCard(
        key: const ValueKey('stats:effort'),
        title: s.effortTitle,
        value: report.estimatedCompletions == 0
            ? '—'
            : s.effortValue(report.completedEffortMinutes),
        detail: report.estimatedCompletions == 0
            ? s.effortNoEstimate
            : s.effortDetail(report.estimatedCompletions, report.completed),
      ),
      _StatCard(
        key: const ValueKey('stats:overdue'),
        title: s.overdueNow,
        value: s.count(latest?.overdue ?? 0),
        detail: '${s.backlogNow} ${s.count(latest?.backlog ?? 0)}',
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 10.0;
        final width = constraints.maxWidth;
        final columns = width >= 760
            ? 5
            : width >= 520
            ? 3
            : 2;
        final cardWidth = (width - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in cards) SizedBox(width: cardWidth, child: card),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    super.key,
    required this.title,
    required this.value,
    required this.detail,
  });

  final String title;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: ds.surface,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
        border: Border.all(color: ds.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: R9Type.micro.copyWith(color: ds.muted)),
          const SizedBox(height: 4),
          Text(value, style: R9Type.sectionTitle.copyWith(color: ds.ink)),
          const SizedBox(height: 2),
          Text(
            detail,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: R9Type.micro.copyWith(color: ds.faint),
          ),
        ],
      ),
    );
  }
}

class _TrendSection extends StatelessWidget {
  const _TrendSection({
    required this.title,
    required this.items,
    required this.color,
  });

  final String title;
  final List<(String, int)> items;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final maxValue = items.fold<int>(0, (m, item) => item.$2 > m ? item.$2 : m);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: R9Type.rowTitle.copyWith(color: ds.ink)),
        const SizedBox(height: 8),
        for (final (label, value) in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Text(
                    label,
                    style: R9Type.micro.copyWith(color: ds.muted),
                  ),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r1)),
                    child: Container(
                      height: 8,
                      color: ds.surface2,
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: maxValue == 0 ? 0 : value / maxValue,
                        child: Container(color: color),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 26,
                  child: Text(
                    '$value',
                    textAlign: TextAlign.right,
                    style: R9Type.micro.copyWith(color: ds.ink2),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _OverdueSection extends StatelessWidget {
  const _OverdueSection({required this.report, required this.s});

  final TodoStatsReport report;
  final R9StatsStrings s;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final points = report.overdueTrend;
    final maxValue = points.fold<int>(
      0,
      (m, p) => [m, p.overdue, p.backlog].reduce((a, b) => a > b ? a : b),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.overdueTrend, style: R9Type.rowTitle.copyWith(color: ds.ink)),
        const SizedBox(height: 6),
        Row(
          children: [
            _legend(context, ds.warn, s.overdueLegend),
            const SizedBox(width: 12),
            _legend(context, ds.primary, s.backlogLegend),
          ],
        ),
        const SizedBox(height: 8),
        for (final point in points)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Text(
                    '${point.day.month.toString().padLeft(2, '0')}-'
                    '${point.day.day.toString().padLeft(2, '0')}',
                    style: R9Type.micro.copyWith(color: ds.muted),
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final scale = maxValue == 0
                          ? 0.0
                          : constraints.maxWidth / maxValue;
                      final open = (point.backlog - point.overdue) * scale;
                      return Container(
                        height: 8,
                        color: ds.surface2,
                        child: Row(
                          children: [
                            Container(
                              width: point.overdue * scale,
                              color: ds.warn,
                            ),
                            Container(width: open, color: ds.primary),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 68,
                  child: Text(
                    '${point.overdue}/${point.backlog}',
                    textAlign: TextAlign.right,
                    style: R9Type.micro.copyWith(color: ds.ink2),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _legend(BuildContext context, Color color, String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: 4),
      Text(label, style: R9Type.micro.copyWith(color: context.r9.muted)),
    ],
  );
}

class _AgentEfficiencySection extends ConsumerStatefulWidget {
  const _AgentEfficiencySection({
    required this.period,
    required this.day,
    required this.s,
  });

  final TodoStatsPeriod period;
  final DateTime day;
  final R9StatsStrings s;

  @override
  ConsumerState<_AgentEfficiencySection> createState() =>
      _AgentEfficiencySectionState();
}

class _AgentEfficiencySectionState
    extends ConsumerState<_AgentEfficiencySection> {
  String? _spaceFilter;

  String _spaceLabel(SpaceRecord space) {
    if (space.slug == personalSpaceSlug) return widget.s.agentSpacePersonal;
    if (space.slug == sharedSpaceSlug) return widget.s.agentSpaceShared;
    return space.name;
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = widget.s;
    final spaces =
        ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    final hasCustomSpace = spaces.any(
      (space) => !isBuiltInSpaceSlug(space.slug),
    );
    final effectiveSpace =
        _spaceFilter != null &&
            spaces.any((space) => space.slug == _spaceFilter)
        ? _spaceFilter
        : null;
    final async = ref.watch(
      agentEfficiencyProvider((
        period: widget.period,
        day: widget.day,
        spaceId: effectiveSpace,
      )),
    );
    final groups = async.valueOrNull;

    return Column(
      key: const ValueKey('stats:agent:section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          s.agentEfficiencyTitle,
          style: R9Type.rowTitle.copyWith(color: ds.ink),
        ),
        const SizedBox(height: 2),
        Text(
          s.agentEfficiencySubtitle,
          style: R9Type.micro.copyWith(color: ds.faint),
        ),
        if (hasCustomSpace) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 0,
            children: [
              R9Chip(
                key: const ValueKey('stats:agent:space:all'),
                label: s.agentAllSpaces,
                selected: effectiveSpace == null,
                onTap: () => setState(() => _spaceFilter = null),
              ),
              for (final space in spaces)
                R9Chip(
                  key: ValueKey('stats:agent:space:${space.slug}'),
                  label: _spaceLabel(space),
                  selected: effectiveSpace == space.slug,
                  onTap: () => setState(() => _spaceFilter = space.slug),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        if (async.hasError && groups == null)
          Text(s.loadFailed, style: R9Type.meta.copyWith(color: ds.danger))
        else if (groups == null)
          Text(s.loading, style: R9Type.meta.copyWith(color: ds.muted))
        else if (groups.isEmpty)
          Container(
            key: const ValueKey('stats:agent:empty'),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            decoration: BoxDecoration(
              color: ds.surface,
              borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
              border: Border.all(color: ds.line),
            ),
            child: Text(
              s.agentEfficiencyEmpty,
              style: R9Type.meta.copyWith(color: ds.muted),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: ds.surface,
              borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
              border: Border.all(color: ds.line),
            ),
            child: Column(
              children: [
                for (var i = 0; i < groups.length; i++) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, color: ds.line),
                  _AgentEfficiencyRow(group: groups[i], s: s),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _AgentEfficiencyRow extends StatelessWidget {
  const _AgentEfficiencyRow({required this.group, required this.s});

  final AgentEfficiencyGroup group;
  final R9StatsStrings s;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final (badgeBg, badgeFg) = switch (group.confidence) {
      AgentEfficiencyConfidence.high => (
        ds.primary.withValues(alpha: 0.14),
        ds.primary,
      ),
      AgentEfficiencyConfidence.medium => (
        ds.primary.withValues(alpha: 0.08),
        ds.primary,
      ),
      AgentEfficiencyConfidence.low => (
        ds.muted.withValues(alpha: 0.12),
        ds.muted,
      ),
      AgentEfficiencyConfidence.none => (ds.surface2, ds.faint),
    };
    final titleBlock = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '${group.modelId} · ${group.agentName}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: R9Type.meta.copyWith(
              color: ds.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Container(
          key: ValueKey(
            'stats:agent:confidence:${group.agentName}:${group.modelId}',
          ),
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            color: badgeBg,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            s.agentConfidenceLabel(group.confidence),
            style: R9Type.micro.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: badgeFg,
            ),
          ),
        ),
      ],
    );

    final metrics = [
      _metric(
        context,
        s.agentEfficiencyLabel,
        s.agentEfficiencyValue(group.efficiency),
        emphasize: group.efficiency != null,
      ),
      _metric(context, s.agentCompletedLabel, '${group.completed}'),
      _metric(
        context,
        s.agentSuccessRateLabel,
        s.agentSuccessRateValue(group.successRate),
      ),
      _metric(
        context,
        s.agentAvgDurationLabel,
        s.agentAvgDurationValue(group.avgActualMinutes),
      ),
    ];

    return Padding(
      key: ValueKey('stats:agent:row:${group.agentName}:${group.modelId}'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 520) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 6),
                Wrap(spacing: 14, runSpacing: 6, children: metrics),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 12),
              Wrap(spacing: 16, runSpacing: 4, children: metrics),
            ],
          );
        },
      ),
    );
  }

  Widget _metric(
    BuildContext context,
    String label,
    String value, {
    bool emphasize = false,
  }) {
    final ds = context.r9;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('$label ', style: R9Type.micro.copyWith(color: ds.faint)),
        Text(
          value,
          style: R9Type.micro.copyWith(
            color: emphasize ? ds.ink : ds.ink2,
            fontWeight: emphasize ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
