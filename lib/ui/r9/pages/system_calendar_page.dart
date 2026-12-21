import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/providers/system_calendar_provider.dart';
import '../../../domain/services/system_calendar_service.dart';
import '../../../l10n/r9_system_calendar_strings.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';

/// Read-only view of Android/iOS system calendars with per-calendar toggles
/// (stored locally) and graceful permission degradation.
class R9SystemCalendarPage extends ConsumerWidget {
  const R9SystemCalendarPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final s = R9SystemCalendarStrings(Localizations.localeOf(context));
    final async = ref.watch(systemCalendarSnapshotProvider);
    final snapshot = async.valueOrNull;

    final back = R9IconButton(
      icon: Icons.arrow_back,
      iconSize: 18,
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
          body = _Granted(snapshot: snapshot, s: s);
      }
    }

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
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  desktop ? 26 : 16,
                  desktop ? 18 : 12,
                  desktop ? 26 : 16,
                  28,
                ),
                children: [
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
        ),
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
        borderRadius: BorderRadius.circular(R9Size.r5),
        border: Border.all(color: ds.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: R9Type.rowTitle.copyWith(color: ds.ink)),
          const SizedBox(height: 6),
          Text(
            text,
            style: R9Type.meta.copyWith(color: ds.muted, height: 1.5),
          ),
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
    final enabled = ref.watch(systemCalendarEnabledProvider) ?? const <String>{};
    final byDay = <DateTime, List<ExternalCalendarEvent>>{};
    for (final event in snapshot.events) {
      final day = DateTime(event.start.year, event.start.month, event.start.day);
      byDay.putIfAbsent(day, () => []).add(event);
    }
    final days = byDay.keys.toList()..sort();

    String two(int value) => value.toString().padLeft(2, '0');
    String time(DateTime value) => '${two(value.hour)}:${two(value.minute)}';
    String dayLabel(DateTime day) =>
        '${day.year}-${two(day.month)}-${two(day.day)}';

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
                  borderRadius: BorderRadius.circular(R9Size.r4),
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
