import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/todo_defaults_provider.dart';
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
    final lookbackDays = ref.watch(todoOverdueLookbackProvider);
    final upcomingDays = ref.watch(todoUpcomingDaysProvider);
    final sortMode = ref.watch(todoSortModeProvider);
    final autoCompleteParent = ref.watch(autoCompleteParentProvider);
    final defaultReminder = ref.watch(defaultReminderTimeProvider);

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
              key: const ValueKey('settings:series-cap'),
              label: s.seriesCap,
              description: s.seriesCapDesc,
              allLabel: s.seriesCapAll,
              value: cap,
              onChanged: (value) =>
                  ref.read(todoSeriesCapProvider.notifier).set(value),
            ),
            _ChoiceRow(
              key: const ValueKey('settings:overdue-lookback'),
              label: s.overdueLookback,
              description: s.overdueLookbackDesc,
              value: lookbackDays,
              options: [
                for (final days in kOverdueLookbackChoices)
                  R9SegmentedOption(days, s.daysChoice(days)),
              ],
              onChanged: (value) =>
                  ref.read(todoOverdueLookbackProvider.notifier).set(value),
            ),
            _ChoiceRow(
              key: const ValueKey('settings:upcoming-window'),
              label: s.upcomingWindow,
              description: s.upcomingWindowDesc,
              value: upcomingDays,
              options: [
                for (final days in kUpcomingDaysChoices)
                  R9SegmentedOption(
                    days,
                    days == 365 ? s.upcomingYear : s.daysChoice(days),
                  ),
              ],
              onChanged: (value) =>
                  ref.read(todoUpcomingDaysProvider.notifier).set(value),
            ),
            _TodoSortRow(
              label: s.todoSort,
              description: s.todoSortDesc,
              defaultLabel: s.todoSortDefault,
              ascLabel: s.todoSortAsc,
              descLabel: s.todoSortDescLabel,
              createdLabel: s.todoSortCreated,
              customLabel: s.todoSortCustom,
              customHint: s.todoSortCustomHint,
              value: sortMode,
              onChanged: (value) =>
                  ref.read(todoSortModeProvider.notifier).set(value),
            ),
          ],
        ),
        R9SectionHead(label: s.newTodoDefaultsSection),
        R9SettingsCard(
          children: [
            R9SettingsToggleRow(
              key: const ValueKey('settings:auto-complete-parent'),
              label: s.autoCompleteParent,
              description: s.autoCompleteParentDesc,
              value: autoCompleteParent,
              onChanged: (value) =>
                  ref.read(autoCompleteParentProvider.notifier).set(value),
            ),
            _DefaultReminderRow(
              label: s.defaultReminder,
              description: s.defaultReminderDesc,
              offLabel: s.defaultReminderOff,
              clearLabel: s.defaultReminderClear,
              minutes: defaultReminder,
              onChanged: (value) =>
                  ref.read(defaultReminderTimeProvider.notifier).set(value),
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
    super.key,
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
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 13,
                    color: ds.ink,
                  ),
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

/// One settings row whose control is a segmented choice over a fixed set of
/// integer window values (R9.1 §43): overdue lookback or upcoming preview.
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    super.key,
    required this.label,
    required this.description,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String description;
  final int value;
  final List<R9SegmentedOption<int>> options;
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
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 13,
                    color: ds.ink,
                  ),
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
            options: options,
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
    required this.createdLabel,
    required this.customLabel,
    required this.customHint,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String defaultLabel;
  final String ascLabel;
  final String descLabel;
  final String createdLabel;
  final String customLabel;
  final String customHint;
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
          // Five modes do not fit one row on a phone, so the control wraps
          // instead of overflowing. Labels stay exactly as the earlier
          // three-mode control had them.
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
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
              R9Segmented<TodoSortMode>(
                mini: true,
                value: value,
                onChanged: onChanged,
                options: [
                  R9SegmentedOption(TodoSortMode.createdNewest, createdLabel),
                  R9SegmentedOption(TodoSortMode.custom, customLabel),
                ],
              ),
            ],
          ),
          if (value == TodoSortMode.custom) ...[
            const SizedBox(height: 6),
            Text(customHint, style: R9Type.meta.copyWith(color: ds.muted)),
          ],
        ],
      ),
    );
  }
}

/// Default reminder clock for new records. Off by default; the time can be
/// changed or cleared, and only applies to records created afterwards.
class _DefaultReminderRow extends StatelessWidget {
  const _DefaultReminderRow({
    required this.label,
    required this.description,
    required this.offLabel,
    required this.clearLabel,
    required this.minutes,
    required this.onChanged,
  });

  final String label;
  final String description;
  final String offLabel;
  final String clearLabel;
  final int? minutes;
  final ValueChanged<int?> onChanged;

  Future<void> _pick(BuildContext context) async {
    final initial = TimeOfDay(
      hour: (minutes ?? 9 * 60) ~/ 60,
      minute: (minutes ?? 9 * 60) % 60,
    );
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return;
    onChanged(picked.hour * 60 + picked.minute);
  }

  String get _valueLabel {
    final value = minutes;
    if (value == null) return offLabel;
    final hour = (value ~/ 60).toString().padLeft(2, '0');
    final minute = (value % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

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
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 13,
                    color: ds.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(description, style: R9Type.meta.copyWith(color: ds.muted)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          R9Button(
            key: const ValueKey('settings:default-reminder'),
            label: _valueLabel,
            small: true,
            onPressed: () => _pick(context),
          ),
          if (minutes != null) ...[
            const SizedBox(width: 6),
            R9Button(
              key: const ValueKey('settings:default-reminder-clear'),
              label: clearLabel,
              variant: R9ButtonVariant.ghost,
              small: true,
              onPressed: () => onChanged(null),
            ),
          ],
        ],
      ),
    );
  }
}
