import 'package:dayspark_contracts/dayspark_contracts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/search_provider.dart';
import '../../../domain/providers/spaces_provider.dart';
import '../../../domain/providers/task_allocations_provider.dart';
import '../../../domain/services/search_filter.dart';
import '../../../l10n/r9_strings.dart';
import '../data.dart';
import '../feedback.dart';
import '../format.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import 'editors.dart';
import 'pickers/date_pickers.dart';

Future<void> showFilterSheet(BuildContext context, WidgetRef ref) async {
  final workspace = ref.read(r9WorkspaceProvider);
  final calendars = ref.read(r9CalendarsProvider);
  final tags = ref.read(r9TagsProvider);
  var spaceFilter = workspace.spaceFilter;
  var calendarId = workspace.calendarFilterId;
  var tagId = workspace.tagFilterId;
  var autonomy = workspace.autonomyFilter;

  String spaceLabel(BuildContext context, SpaceRecord space) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    if (space.slug == personalSpaceSlug) return zh ? '个人' : 'Personal';
    if (space.slug == sharedSpaceSlug) return zh ? '共享' : 'Shared';
    return space.name;
  }

  await showR9Sheet<void>(
    context,
    desktopDialog: true,
    builder: (sheetContext) => Consumer(
      builder: (sheetContext, sheetRef, _) {
        final spaces =
            sheetRef.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
        return StatefulBuilder(
          builder: (sheetContext, setState) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sheetHead(sheetContext, r9s.filterTodos),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (spaces.isNotEmpty) ...[
                      R9SectionHead(
                        label:
                            Localizations.localeOf(sheetContext).languageCode ==
                                'zh'
                            ? '空间'
                            : 'Spaces',
                      ),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          R9Chip(
                            label: r9s.all,
                            selected: spaceFilter == null,
                            onTap: () => setState(() => spaceFilter = null),
                          ),
                          for (final space in spaces)
                            R9Chip(
                              label: spaceLabel(sheetContext, space),
                              selected: spaceFilter == space.slug,
                              leading: R9Dot(
                                color: r9ColorFromHex(space.color),
                                size: 6,
                              ),
                              onTap: () =>
                                  setState(() => spaceFilter = space.slug),
                            ),
                        ],
                      ),
                    ],
                    R9SectionHead(label: r9s.calendars),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        R9Chip(
                          label: r9s.all,
                          selected: calendarId == null,
                          onTap: () => setState(() => calendarId = null),
                        ),
                        for (final calendar in calendars.values)
                          R9Chip(
                            label: calendar.name,
                            selected: calendarId == calendar.id,
                            leading: R9Dot(
                              color: r9CalendarColor(
                                calendars,
                                calendar.id,
                                sheetContext,
                              ),
                              size: 6,
                            ),
                            onTap: () =>
                                setState(() => calendarId = calendar.id),
                          ),
                      ],
                    ),
                    R9SectionHead(label: r9s.tags),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        R9Chip(
                          label: r9s.all,
                          selected: tagId == null,
                          onTap: () => setState(() => tagId = null),
                        ),
                        for (final tag in tags)
                          R9Chip(
                            label: tag.name,
                            selected: tagId == tag.id,
                            leading: R9Dot(
                              color: r9ColorFromHex(tag.color),
                              size: 6,
                            ),
                            onTap: () => setState(() => tagId = tag.id),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    R9SectionHead(label: r9s.autonomySection),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        R9Chip(
                          label: r9s.all,
                          selected: autonomy == null,
                          onTap: () => setState(() => autonomy = null),
                        ),
                        R9Chip(
                          label: r9s.autonomyAutonomous,
                          selected: autonomy == aiAutonomyAutonomous,
                          onTap: () =>
                              setState(() => autonomy = aiAutonomyAutonomous),
                        ),
                        R9Chip(
                          label: r9s.autonomyHumanRequired,
                          selected: autonomy == aiAutonomyHumanRequired,
                          onTap: () => setState(
                            () => autonomy = aiAutonomyHumanRequired,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      r9s.filterNote,
                      style: R9Type.meta.copyWith(color: sheetContext.r9.muted),
                    ),
                  ],
                ),
              ),
            ),
            _sheetFoot(
              sheetContext,
              actions: [
                R9Button(
                  label: r9s.clearFilters,
                  variant: R9ButtonVariant.ghost,
                  onPressed: () {
                    ref.read(r9WorkspaceProvider.notifier).clearFilter();
                    Navigator.of(sheetContext).pop();
                  },
                ),
                R9Button(
                  label: r9s.apply,
                  variant: R9ButtonVariant.primary,
                  onPressed: () {
                    ref.read(r9WorkspaceProvider.notifier)
                      ..setSpaceFilter(spaceFilter)
                      ..setFilter(
                        calendarId: calendarId,
                        tagId: tagId,
                        autonomy: autonomy,
                      );
                    Navigator.of(sheetContext).pop();
                  },
                ),
              ],
            ),
          ],
        ),
        );
      },
    ),
  );
}

Future<void> showArrangeSheet(
  BuildContext context,
  WidgetRef ref, {
  required Todo todo,
  String? occurrenceId,
  DateTime? date,
  TaskAllocation? editing,
}) async {
  // A recurring to-do cannot take a plan without naming the occurrence; the
  // writer rejects it, so ask here instead of failing on a hidden exception.
  var targetOccurrence = occurrenceId ?? editing?.occurrenceId;
  if (editing == null && targetOccurrence == null && r9TodoRecurring(todo)) {
    final selected = await showR9OccurrencePicker(context, ref, todo: todo);
    if (selected == null || !context.mounted) return;
    targetOccurrence = selected.occurrenceId;
  }
  final existingStart = editing?.startAt.toLocal();
  final existingEnd = editing?.endAt.toLocal();
  final value = await showR9SchedulePicker(
    context,
    ref,
    date: existingStart ?? date ?? DateTime.now(),
    // Propose a time so Apply is one tap away; the picker still lets the user
    // move it. On another day, 09:00 is the honest default (SPEC §6.1).
    start: existingStart ?? _defaultPlanStart(date ?? DateTime.now()),
    end: existingEnd,
    excludeAllocationId: editing?.id,
  );
  if (value == null || !context.mounted) return;
  try {
    if (editing != null) {
      await ref.read(rescheduleTaskAllocationProvider)(
        id: editing.id,
        startAt: value.start,
        endAt: value.end,
      );
    } else {
      await ref.read(createTaskAllocationProvider)(
        todoId: todo.id,
        startAt: value.start,
        endAt: value.end,
        occurrenceId: targetOccurrence,
      );
    }
  } catch (error) {
    debugPrint('r9 arrange: write failed: $error');
    if (context.mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showR9SnackBar(SnackBar(content: Text(r9s.arrangeFailed)));
    }
    return;
  }
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showR9SnackBar(
      SnackBar(
        content: Text(
          r9s.arranged(
            r9Md(value.start),
            r9Clock(value.start),
            r9Clock(value.end),
          ),
        ),
      ),
    );
}

DateTime _defaultPlanStart(DateTime date) {
  final day = r9Day(date);
  final now = DateTime.now();
  if (!r9SameDay(day, now)) {
    return DateTime(day.year, day.month, day.day, 9);
  }
  final minutes = ((now.hour * 60 + now.minute + 29) ~/ 30) * 30 % (24 * 60);
  return DateTime(day.year, day.month, day.day, minutes ~/ 60, minutes % 60);
}

Widget _sheetHead(BuildContext context, String title) {
  final ds = context.r9;
  return Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 12, 8),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: R9Type.sheetTitle.copyWith(color: ds.ink)),
        ),
        R9IconButton(
          icon: Icons.close,
          iconSize: 15,
          tooltip: r9s.close,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

Widget _sheetFoot(BuildContext context, {required List<Widget> actions}) {
  final ds = context.r9;
  return Container(
    padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: ds.lineSoft)),
    ),
    child: Row(
      children: [
        const Spacer(),
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          actions[i],
        ],
      ],
    ),
  );
}

/// Search filter sheet (R12 B3.4): completion status, date range, calendar and
/// tag. Applies on close via the Apply button; Clear removes every filter.
Future<void> showSearchFilterSheet(BuildContext context, WidgetRef ref) async {
  final calendars = ref.read(r9CalendarsProvider);
  final tags = ref.read(r9TagsProvider);
  var filter = ref.read(searchFilterProvider);
  final now = DateTime.now();

  await showR9Sheet<void>(
    context,
    desktopDialog: true,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setState) {
        Future<void> pickDate({required bool from}) async {
          final initial = from
              ? (filter.dateFrom ?? now)
              : (filter.dateTo ?? filter.dateFrom ?? now);
          final picked = await showR9BrowsePicker(
            sheetContext,
            initial: initial,
          );
          if (picked == null) return;
          setState(() {
            filter = filter.copyWith(
              datePreset: SearchDatePreset.custom,
              dateFrom: from ? picked : filter.dateFrom,
              dateTo: from ? filter.dateTo : picked,
            );
          });
        }

        String dateLabel(DateTime? value) => value == null
            ? r9s.searchFilterPickDate
            : '${value.year}-${value.month.toString().padLeft(2, '0')}-'
                  '${value.day.toString().padLeft(2, '0')}';

        return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetHead(sheetContext, r9s.searchFilterTitle),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      R9SectionHead(label: r9s.searchFilterStatus),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final option in SearchStatusFilter.values)
                            R9Chip(
                              key: ValueKey('search-filter:status:${option.name}'),
                              label: switch (option) {
                                SearchStatusFilter.any => r9s.searchFilterAll,
                                SearchStatusFilter.open => r9s.searchFilterOpen,
                                SearchStatusFilter.completed =>
                                  r9s.searchFilterCompleted,
                              },
                              selected: filter.status == option,
                              onTap: () =>
                                  setState(() => filter = filter.copyWith(status: option)),
                            ),
                        ],
                      ),
                      R9SectionHead(label: r9s.searchFilterDate),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final option in SearchDatePreset.values)
                            R9Chip(
                              key: ValueKey('search-filter:date:${option.name}'),
                              label: switch (option) {
                                SearchDatePreset.any => r9s.searchFilterAll,
                                SearchDatePreset.today => r9s.searchFilterToday,
                                SearchDatePreset.next7Days => r9s.searchFilterNext7,
                                SearchDatePreset.thisMonth => r9s.searchFilterThisMonth,
                                SearchDatePreset.custom => r9s.searchFilterCustom,
                              },
                              selected: filter.datePreset == option,
                              onTap: () => setState(() {
                                filter = filter.copyWith(
                                  datePreset: option,
                                  dateFrom: option == SearchDatePreset.custom
                                      ? filter.dateFrom
                                      : null,
                                  dateTo: option == SearchDatePreset.custom
                                      ? filter.dateTo
                                      : null,
                                );
                              }),
                            ),
                        ],
                      ),
                      if (filter.datePreset == SearchDatePreset.custom) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: R9Chip(
                                key: const ValueKey('search-filter:date-from'),
                                icon: Icons.event_outlined,
                                label:
                                    '${r9s.searchFilterFrom} ${dateLabel(filter.dateFrom)}',
                                onTap: () => pickDate(from: true),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: R9Chip(
                                key: const ValueKey('search-filter:date-to'),
                                icon: Icons.event_outlined,
                                label:
                                    '${r9s.searchFilterTo} ${dateLabel(filter.dateTo)}',
                                onTap: () => pickDate(from: false),
                              ),
                            ),
                          ],
                        ),
                      ],
                      R9SectionHead(label: r9s.searchFilterCalendar),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          R9Chip(
                            label: r9s.searchFilterAll,
                            selected: filter.calendarId == null,
                            onTap: () => setState(
                              () => filter = filter.copyWith(calendarId: null),
                            ),
                          ),
                          for (final calendar in calendars.values)
                            R9Chip(
                              label: calendar.name,
                              selected: filter.calendarId == calendar.id,
                              leading: R9Dot(
                                color: r9CalendarColor(
                                  calendars,
                                  calendar.id,
                                  sheetContext,
                                ),
                                size: 6,
                              ),
                              onTap: () => setState(
                                () => filter = filter.copyWith(
                                  calendarId: calendar.id,
                                ),
                              ),
                            ),
                        ],
                      ),
                      R9SectionHead(label: r9s.searchFilterTag),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          R9Chip(
                            label: r9s.searchFilterAll,
                            selected: filter.tagId == null,
                            onTap: () => setState(
                              () => filter = filter.copyWith(tagId: null),
                            ),
                          ),
                          for (final tag in tags)
                            R9Chip(
                              label: tag.name,
                              selected: filter.tagId == tag.id,
                              leading: R9Dot(
                                color: r9ColorFromHex(tag.color),
                                size: 6,
                              ),
                              onTap: () => setState(
                                () => filter = filter.copyWith(tagId: tag.id),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        r9s.searchFilterNote,
                        style: R9Type.meta.copyWith(color: sheetContext.r9.muted),
                      ),
                    ],
                  ),
                ),
              ),
              _sheetFoot(
                sheetContext,
                actions: [
                  R9Button(
                    key: const ValueKey('search-filter:clear'),
                    label: r9s.searchFilterClear,
                    variant: R9ButtonVariant.ghost,
                    onPressed: () {
                      ref.read(searchFilterProvider.notifier).clear();
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                  R9Button(
                    key: const ValueKey('search-filter:apply'),
                    label: r9s.apply,
                    variant: R9ButtonVariant.primary,
                    onPressed: () {
                      ref.read(searchFilterProvider.notifier).set(filter);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
                ],
              ),
            ],
        );
      },
    ),
  );
}
