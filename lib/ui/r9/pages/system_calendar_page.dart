import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/providers/system_calendar_provider.dart';
import '../../../domain/services/system_calendar_service.dart';
import '../../../domain/services/system_calendar_sync.dart';
import '../../../l10n/r9_strings.dart';
import '../../../l10n/r9_system_calendar_strings.dart';
import '../feedback.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';

/// System calendar page: per-calendar visibility (read-only overlay), the
/// dedicated DaySpark two-way sync controls, write-back rules, conflict
/// resolution and cleanup.
class R9SystemCalendarPage extends ConsumerStatefulWidget {
  const R9SystemCalendarPage({super.key, this.embedded = false});

  /// True when rendered inside the desktop Settings right pane, where the
  /// Settings column already owns navigation and back.
  final bool embedded;

  @override
  ConsumerState<R9SystemCalendarPage> createState() =>
      _R9SystemCalendarPageState();
}

class _R9SystemCalendarPageState extends ConsumerState<R9SystemCalendarPage> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final s = R9SystemCalendarStrings(Localizations.localeOf(context));
    final async = ref.watch(systemCalendarSnapshotProvider);
    final snapshot = async.valueOrNull;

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

    Future<void> requestAccess() async {
      await ref.read(systemCalendarServiceProvider).requestAccess();
      ref.invalidate(systemCalendarSnapshotProvider);
    }

    Widget body;
    if (snapshot == null) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          async.hasError ? s.retry : s.loading,
          style: R9Type.meta.copyWith(color: ds.muted),
        ),
      );
    } else {
      switch (snapshot.access) {
        case SystemCalendarAccess.unsupported:
          body = _Notice(title: s.unsupportedTitle, text: s.unsupportedBody);
        case SystemCalendarAccess.notDetermined:
          body = _Notice(
            title: s.notDeterminedTitle,
            text: s.notDeterminedBody,
            actionLabel: s.grantAccess,
            onAction: requestAccess,
          );
        case SystemCalendarAccess.denied:
          body = _Notice(
            title: s.deniedTitle,
            text: s.deniedBody,
            actionLabel: s.retry,
            onAction: () async {
              ref.invalidate(systemCalendarSnapshotProvider);
            },
          );
        case SystemCalendarAccess.granted:
          body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SyncSection(s: s),
              const SizedBox(height: 16),
              _Granted(snapshot: snapshot, s: s),
            ],
          );
      }
    }

    final scrollBody = Scrollbar(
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
              constraints: const BoxConstraints(maxWidth: 880),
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
                  body,
                  const SizedBox(height: 16),
                  Text(
                    s.readOnlyNote,
                    style: R9Type.micro.copyWith(color: ds.faint, height: 1.6),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (widget.embedded && desktop) return scrollBody;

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
        Expanded(child: scrollBody),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    required this.title,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String text;
  final String? actionLabel;
  final Future<void> Function()? onAction;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ds.surface,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
        border: Border.all(color: ds.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: R9Type.rowTitle.copyWith(color: ds.ink)),
          const SizedBox(height: 6),
          Text(text, style: R9Type.meta.copyWith(color: ds.muted, height: 1.5)),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 10),
            R9Button(
              key: const ValueKey('system-calendar:grant'),
              label: actionLabel!,
              small: true,
              onPressed: () => onAction!(),
            ),
          ],
        ],
      ),
    );
  }
}

String _two(int value) => value.toString().padLeft(2, '0');

String _clockText(DateTime value) =>
    '${_two(value.hour)}:${_two(value.minute)}';

String _dayText(DateTime value) =>
    '${value.year}-${_two(value.month)}-${_two(value.day)}';

String _rangeText(
  DateTime start,
  DateTime end,
  bool allDay,
  String allDayLabel,
) {
  if (allDay) return '${_dayText(start)} · $allDayLabel';
  return '${_dayText(start)} ${_clockText(start)}–${_clockText(end)}';
}

class _SyncSection extends ConsumerWidget {
  const _SyncSection({required this.s});

  final R9SystemCalendarStrings s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final prefs = ref.watch(systemCalendarSyncPrefsProvider);
    final status = ref.watch(systemCalendarSyncStatusProvider);
    final writeAccess = ref
        .watch(systemCalendarWriteAccessProvider)
        .valueOrNull;

    Future<void> requestWrite() async {
      final service = ref.read(systemCalendarServiceProvider);
      await service.requestWriteAccess();
      ref.invalidate(systemCalendarWriteAccessProvider);
      if (prefs.enabled) {
        ref
            .read(systemCalendarSyncRuntimeProvider)
            .requestSync(immediate: true);
      }
    }

    Future<void> toggleSync(bool value) async {
      final notifier = ref.read(systemCalendarSyncPrefsProvider.notifier);
      if (!value) {
        await notifier.setEnabled(false);
        return;
      }
      final service = ref.read(systemCalendarServiceProvider);
      var access = await service.checkWriteAccess();
      if (access != SystemCalendarAccess.granted) {
        access = await service.requestWriteAccess();
      }
      if (!context.mounted) return;
      ref.invalidate(systemCalendarWriteAccessProvider);
      if (access != SystemCalendarAccess.granted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showR9SnackBar(SnackBar(content: Text(s.writePermissionMissing)));
        return;
      }
      await notifier.setEnabled(true);
      ref.read(systemCalendarSyncRuntimeProvider).requestSync(immediate: true);
    }

    Future<void> confirmCleanup() async {
      final confirmed = await showDialog<bool>(
        context: context,
        animationStyle: R9Motion.dialogStyle(context),
        builder: (dialogContext) => AlertDialog(
          title: Text(s.cleanupConfirmTitle),
          content: Text(s.cleanupConfirmBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(s.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(s.remove),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final engine = ref.read(systemCalendarSyncEngineProvider);
      final ok = await engine.cleanupDedicatedCalendar();
      if (!context.mounted) return;
      if (ok) {
        await ref
            .read(systemCalendarSyncPrefsProvider.notifier)
            .setEnabled(false);
        ref.invalidate(systemCalendarSnapshotProvider);
        ref.invalidate(systemCalendarCalendarsProvider);
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(
            context,
          )?.showR9SnackBar(SnackBar(content: Text(s.cleanupDone)));
        }
      } else {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showR9SnackBar(SnackBar(content: Text(s.cleanupFailed)));
      }
    }

    Future<void> setMode(SystemCalendarSyncMode mode) async {
      await ref.read(systemCalendarSyncPrefsProvider.notifier).setMode(mode);
      if (ref.read(systemCalendarSyncPrefsProvider).enabled) {
        ref
            .read(systemCalendarSyncRuntimeProvider)
            .requestSync(immediate: true);
      }
    }

    Future<void> retrySync() async {
      final service = ref.read(systemCalendarServiceProvider);
      if (status.needsWritePermission || status.error == 'permission') {
        await service.requestWriteAccess();
        ref.invalidate(systemCalendarWriteAccessProvider);
      }
      ref.read(systemCalendarSyncRuntimeProvider).requestSync(immediate: true);
    }

    final syncControls = <Widget>[
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.syncSwitchLabel,
                  style: R9Type.fieldValue.copyWith(color: ds.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  s.syncDesc,
                  style: R9Type.micro.copyWith(color: ds.muted, height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Switch.adaptive(
            key: const ValueKey('system-calendar:sync-enabled'),
            value: prefs.enabled,
            onChanged: toggleSync,
          ),
        ],
      ),
      if (writeAccess != null &&
          writeAccess != SystemCalendarAccess.granted &&
          (prefs.enabled || writeAccess == SystemCalendarAccess.denied)) ...[
        const SizedBox(height: 8),
        Text(
          s.writePermissionMissing,
          style: R9Type.micro.copyWith(color: ds.warn),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            key: const ValueKey('system-calendar:grant-write'),
            label: s.grantWrite,
            small: true,
            onPressed: requestWrite,
          ),
        ),
      ],
      if (prefs.enabled) ...[
        const SizedBox(height: 10),
        if (status.running)
          Text(s.syncing, style: R9Type.micro.copyWith(color: ds.muted))
        else if (status.error == 'permission' || status.needsWritePermission)
          _statusMessage(
            context,
            s.syncNeedsPermission,
            actionLabel: s.grantWrite,
            onAction: retrySync,
          )
        else if (status.error == 'unsupported')
          Text(s.syncUnsupported, style: R9Type.micro.copyWith(color: ds.warn))
        else if (status.error == 'calendar')
          _statusMessage(
            context,
            s.syncCalendarFailed,
            actionLabel: s.retry,
            onAction: retrySync,
          )
        else if (status.error != null)
          _statusMessage(
            context,
            s.syncGenericFailed,
            actionLabel: s.retry,
            onAction: retrySync,
          )
        else if (status.lastSyncedAt != null)
          Text(
            s.lastSynced(
              '${_dayText(status.lastSyncedAt!)} '
              '${_clockText(status.lastSyncedAt!)}',
            ),
            style: R9Type.micro.copyWith(color: ds.muted),
          ),
        const SizedBox(height: 12),
        Text(s.modeTitle, style: R9Type.micro.copyWith(color: ds.muted)),
        const SizedBox(height: 4),
        _modeRow(
          context,
          key: const ValueKey('system-calendar:mode-source_of_truth'),
          title: s.modeSourceOfTruth,
          desc: s.modeSourceOfTruthDesc,
          selected: prefs.mode == SystemCalendarSyncMode.sourceOfTruth,
          onTap: () => setMode(SystemCalendarSyncMode.sourceOfTruth),
        ),
        _modeRow(
          context,
          key: const ValueKey('system-calendar:mode-write_only'),
          title: s.modeWriteOnly,
          desc: s.modeWriteOnlyDesc,
          selected: prefs.mode == SystemCalendarSyncMode.writeOnly,
          onTap: () => setMode(SystemCalendarSyncMode.writeOnly),
        ),
        _modeRow(
          context,
          key: const ValueKey('system-calendar:mode-ask_on_conflict'),
          title: s.modeAskOnConflict,
          desc: s.modeAskOnConflictDesc,
          selected: prefs.mode == SystemCalendarSyncMode.askOnConflict,
          onTap: () => setMode(SystemCalendarSyncMode.askOnConflict),
        ),
        if (status.failures.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            s.failuresTitle,
            style: R9Type.meta.copyWith(
              color: ds.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          for (final failure in status.failures)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '${failure.entityKey} · ${failure.message}',
                style: R9Type.micro.copyWith(color: ds.danger),
              ),
            ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              key: const ValueKey('system-calendar:retry'),
              label: s.retry,
              small: true,
              onPressed: retrySync,
            ),
          ),
        ],
        if (status.conflicts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            s.conflictsTitle(status.conflicts.length),
            style: R9Type.meta.copyWith(
              color: ds.warn,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              R9Button(
                key: const ValueKey('system-calendar:keep-all-local'),
                label: s.keepAllDaySpark,
                small: true,
                onPressed: () async {
                  await ref
                      .read(systemCalendarSyncEngineProvider)
                      .resolveAllConflicts(keepLocal: true);
                  ref
                      .read(systemCalendarSyncRuntimeProvider)
                      .requestSync(immediate: true);
                },
              ),
              R9Button(
                key: const ValueKey('system-calendar:keep-all-system'),
                label: s.keepAllSystem,
                small: true,
                onPressed: () async {
                  await ref
                      .read(systemCalendarSyncEngineProvider)
                      .resolveAllConflicts(keepLocal: false);
                  ref
                      .read(systemCalendarSyncRuntimeProvider)
                      .requestSync(immediate: true);
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final conflict in status.conflicts)
            _ConflictsCard(
              conflict: conflict,
              s: s,
              onResolve: (keepLocal) async {
                await ref
                    .read(systemCalendarSyncEngineProvider)
                    .resolveConflict(conflict.id, keepLocal: keepLocal);
                ref
                    .read(systemCalendarSyncRuntimeProvider)
                    .requestSync(immediate: true);
              },
            ),
        ],
      ],
      if (prefs.enabled || prefs.calendarId != null) ...[
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            key: const ValueKey('system-calendar:cleanup'),
            label: s.cleanupAction,
            small: true,
            variant: R9ButtonVariant.ghost,
            onPressed: confirmCleanup,
          ),
        ),
      ],
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ds.surface,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
        border: Border.all(color: ds.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(s.syncTitle, style: R9Type.rowTitle.copyWith(color: ds.ink)),
          const SizedBox(height: 8),
          ...syncControls,
        ],
      ),
    );
  }

  Widget _statusMessage(
    BuildContext context,
    String text, {
    required String actionLabel,
    required Future<void> Function() onAction,
  }) {
    final ds = context.r9;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: R9Type.micro.copyWith(color: ds.warn)),
        const SizedBox(height: 6),
        R9Button(label: actionLabel, small: true, onPressed: () => onAction()),
      ],
    );
  }

  Widget _modeRow(
    BuildContext context, {
    required Key key,
    required String title,
    required String desc,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final ds = context.r9;
    return InkWell(
      key: key,
      onTap: onTap,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 16,
              color: selected ? ds.primary : ds.faint,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: R9Type.fieldValue.copyWith(color: ds.ink)),
                  const SizedBox(height: 1),
                  Text(
                    desc,
                    style: R9Type.micro.copyWith(color: ds.muted, height: 1.4),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConflictsCard extends StatelessWidget {
  const _ConflictsCard({
    required this.conflict,
    required this.s,
    required this.onResolve,
  });

  final SystemCalendarConflict conflict;
  final R9SystemCalendarStrings s;
  final Future<void> Function(bool keepLocal) onResolve;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final sys = conflict.systemEvent;
    final localLine = conflict.localDeleted
        ? s.conflictLocalDeleted
        : '${s.localVersion(conflict.localTitle)} · '
              '${_rangeText(conflict.localStart, conflict.localEnd, conflict.localAllDay, s.allDay)}';
    final sysLine = sys == null
        ? s.conflictSystemDeleted
        : '${s.systemVersion(sys.title)} · '
              '${_rangeText(sys.start, sys.end, sys.allDay, s.allDay)}';
    return Container(
      key: ValueKey('system-calendar:conflict:${conflict.id}'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: ds.bg,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        border: Border.all(color: ds.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(localLine, style: R9Type.micro.copyWith(color: ds.ink2)),
          const SizedBox(height: 2),
          Text(sysLine, style: R9Type.micro.copyWith(color: ds.ink2)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              R9Button(
                key: ValueKey('system-calendar:keep-local:${conflict.id}'),
                label: s.keepDaySpark,
                small: true,
                onPressed: () => onResolve(true),
              ),
              R9Button(
                key: ValueKey('system-calendar:keep-system:${conflict.id}'),
                label: s.keepSystem,
                small: true,
                onPressed: () => onResolve(false),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Granted extends ConsumerWidget {
  const _Granted({required this.snapshot, required this.s});

  final SystemCalendarSnapshot snapshot;
  final R9SystemCalendarStrings s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final colors = {
      for (final calendar in snapshot.calendars)
        calendar.id: Color(calendar.colorValue),
    };
    final enabled =
        ref.watch(systemCalendarEnabledProvider) ?? const <String>{};
    final byDay = <DateTime, List<ExternalCalendarEvent>>{};
    for (final event in snapshot.events) {
      final day = DateTime(
        event.start.year,
        event.start.month,
        event.start.day,
      );
      byDay.putIfAbsent(day, () => []).add(event);
    }
    final days = byDay.keys.toList()..sort();

    String time(DateTime value) => _clockText(value);
    String dayLabel(DateTime day) => _dayText(day);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.calendarsTitle, style: R9Type.rowTitle.copyWith(color: ds.ink)),
        const SizedBox(height: 6),
        if (snapshot.calendars.isEmpty)
          Text(s.noCalendars, style: R9Type.meta.copyWith(color: ds.muted))
        else
          for (final calendar in snapshot.calendars)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: Color(calendar.colorValue),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          calendar.name,
                          style: R9Type.fieldValue.copyWith(color: ds.ink),
                        ),
                        if (calendar.accountName != null &&
                            calendar.accountName!.isNotEmpty)
                          Text(
                            s.account(calendar.accountName!),
                            style: R9Type.micro.copyWith(color: ds.faint),
                          ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    key: ValueKey('system-calendar:toggle:${calendar.id}'),
                    value: !enabled.contains(calendar.id),
                    onChanged: (value) => ref
                        .read(systemCalendarEnabledProvider.notifier)
                        .setEnabled(calendar.id, value),
                  ),
                ],
              ),
            ),
        const SizedBox(height: 16),
        Text(s.eventsTitle, style: R9Type.rowTitle.copyWith(color: ds.ink)),
        const SizedBox(height: 6),
        if (days.isEmpty)
          Text(s.noEvents, style: R9Type.meta.copyWith(color: ds.muted))
        else
          for (final day in days) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 4),
              child: Text(
                dayLabel(day),
                style: R9Type.groupLabel.copyWith(color: ds.muted),
              ),
            ),
            for (final event in byDay[day]!)
              Container(
                key: ValueKey('system-calendar:event:${event.id}'),
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                decoration: BoxDecoration(
                  color: ds.surface,
                  borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                  border: Border.all(color: ds.line),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 3,
                      height: 34,
                      decoration: BoxDecoration(
                        color: colors[event.calendarId] ?? ds.primary,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            event.title.isEmpty ? s.untitled : event.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: R9Type.fieldValue.copyWith(color: ds.ink),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            event.allDay
                                ? s.allDay
                                : '${time(event.start)}–${time(event.end)}',
                            style: R9Type.micro.copyWith(color: ds.muted),
                          ),
                          if (event.location != null)
                            Text(
                              event.location!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: R9Type.micro.copyWith(color: ds.faint),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
      ],
    );
  }
}
