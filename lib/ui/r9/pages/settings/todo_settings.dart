import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/todos_ui_prefs_provider.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Settings · 待办. The browsing preferences with real user value.
class R9TodoSettings extends ConsumerWidget {
  const R9TodoSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.r9s;
    final hideCompleted = ref.watch(hideCompletedProvider).valueOrNull ?? false;
    final sixThings = ref.watch(sixThingsModeProvider);
    final showCalendar = ref.watch(todoShowCalendarProvider);
    final showDue = ref.watch(todoShowDueProvider);
    final cap = ref.watch(todoSeriesCapProvider);
    final sortMode = ref.watch(todoSortModeProvider);

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.sectionTodo, intro: s.todoIntro),
        R9SettingsCard(
          children: [
            // One switch, persisted. The prototype keeps a single `showDone`
            // preference (`settings.js` todoSec); a second, session-only
            // "hide completed" switch used to sit below this one and could
            // disagree with it, so both were collapsed into this row.
            R9SettingsToggleRow(
              label: s.showCompleted,
              description: s.showCompletedNote,
              value: !hideCompleted,
              onChanged: (value) => ref.read(setHideCompletedProvider)(!value),
            ),
            R9SettingsToggleRow(
              label: s.listCalendarName,
              description: s.listCalendarNameDesc,
              value: showCalendar,
              onChanged: (value) =>
                  ref.read(todoShowCalendarProvider.notifier).set(value),
            ),
            R9SettingsToggleRow(
              label: s.listDueTime,
              description: s.listDueTimeDesc,
              value: showDue,
              onChanged: (value) =>
                  ref.read(todoShowDueProvider.notifier).set(value),
            ),
            R9SettingsToggleRow(
              label: s.sixThings,
              description: s.sixThingsDesc,
              value: sixThings,
              onChanged: (value) =>
                  ref.read(sixThingsModeProvider.notifier).setEnabled(value),
            ),
            _SeriesCapRow(
              label: s.seriesCap,
              description: s.seriesCapDesc,
              allLabel: s.seriesCapAll,
              value: cap,
              onChanged: (value) =>
                  ref.read(todoSeriesCapProvider.notifier).set(value),
            ),
            _TodoSortRow(
              label: s.todoSort,
              description: s.todoSortDesc,
              defaultLabel: s.todoSortDefault,
              ascLabel: s.todoSortAsc,
              descLabel: s.todoSortDescLabel,
              value: sortMode,
              onChanged: (value) =>
                  ref.read(todoSortModeProvider.notifier).set(value),
            ),
          ],
        ),
        R9SettingsNote(s.sixThingsNote),
      ],
    );
  }
}

/// One settings row whose control is a segmented choice rather than a switch:
/// how many missed occurrences of a series the lists print (R9.1 §13.5.4).
class _SeriesCapRow extends StatelessWidget {
  const _SeriesCapRow({
    required this.label,
    required this.description,
    required this.allLabel,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String allLabel;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: R9Type.fieldLabel.copyWith(fontSize: 13, color: ds.ink),
                ),
                const SizedBox(height: 2),
                Text(description, style: R9Type.meta.copyWith(color: ds.muted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          R9Segmented<int>(
            mini: true,
            value: value,
            onChanged: onChanged,
            options: [
              const R9SegmentedOption(1, '1'),
              const R9SegmentedOption(2, '2'),
              const R9SegmentedOption(3, '3'),
              R9SegmentedOption(0, allLabel),
            ],
          ),
        ],
      ),
    );
  }
}

/// List ordering preference: default order or estimated-effort ascending /
/// descending (R9.1 §13.8). Unestimated items always stay last.
class _TodoSortRow extends StatelessWidget {
  const _TodoSortRow({
    required this.label,
    required this.description,
    required this.defaultLabel,
    required this.ascLabel,
    required this.descLabel,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String defaultLabel;
  final String ascLabel;
  final String descLabel;
  final TodoSortMode value;
  final ValueChanged<TodoSortMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: R9Type.fieldLabel.copyWith(
                        fontSize: 13,
                        color: ds.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: R9Type.meta.copyWith(color: ds.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          R9Segmented<TodoSortMode>(
            mini: true,
            value: value,
            onChanged: onChanged,
            options: [
              R9SegmentedOption(TodoSortMode.defaultOrder, defaultLabel),
              R9SegmentedOption(TodoSortMode.effortAsc, ascLabel),
              R9SegmentedOption(TodoSortMode.effortDesc, descLabel),
            ],
          ),
        ],
      ),
    );
  }
}
