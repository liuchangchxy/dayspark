import 'package:dayspark_recurrence/dayspark_recurrence.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/events_provider.dart';
import '../../../domain/providers/shortcuts_provider.dart';
import '../../../domain/providers/todo_templates_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../domain/records/todo_template.dart';
import '../../../domain/utils/default_calendar.dart';
import '../../../domain/utils/effort.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../composer_draft.dart';
import '../composer_submit.dart';
import '../data.dart';
import '../feedback.dart';
import '../format.dart';
import '../inline_tag_row.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import '../voice_input.dart';
import 'editors.dart';
import 'pickers/date_pickers.dart';
import 'settings/settings_common.dart';
import 'templates.dart';

/// The one draft surface for a to-do and an event, ported from
/// `composer.js`. The desktop instance is an inline card in the workspace's
/// composer slot; the phone instance is a sheet. Both render the same draft.
class R9ComposerSurface extends ConsumerStatefulWidget {
  const R9ComposerSurface({super.key, required this.mobile});

  final bool mobile;

  @override
  ConsumerState<R9ComposerSurface> createState() => _R9ComposerSurfaceState();
}

class _R9ComposerSurfaceState extends ConsumerState<R9ComposerSurface> {
  final _title = TextEditingController();
  final _notes = TextEditingController();
  final _titleFocus = FocusNode();
  bool _submitting = false;
  bool _voiceHint = false;
  String? _syncedTitle;
  String? _syncedNotes;

  @override
  void initState() {
    super.initState();
    final draft = ref.read(r9ComposerProvider);
    final initialTitle = draft?.title ?? '';
    _title.value = TextEditingValue(
      text: initialTitle,
      selection: TextSelection.collapsed(offset: initialTitle.length),
    );
    _notes.value = TextEditingValue(text: draft?.notes ?? '');
    _syncedTitle = _title.text;
    _syncedNotes = _notes.text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _titleFocus.requestFocus();
      // Keep the caret at the end of a prefilled draft; focusing a web text
      // field otherwise paints the whole title as a selection block. The
      // browser applies its own selection after focus, so collapse it again on
      // the next frame rather than with a timer.
      _title.selection = TextSelection.collapsed(offset: _title.text.length);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_titleFocus.hasFocus) return;
        _title.selection = TextSelection.collapsed(offset: _title.text.length);
      });
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  R9ComposerNotifier get _notifier => ref.read(r9ComposerProvider.notifier);

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(r9ComposerProvider);
    if (draft == null) return const SizedBox.shrink();
    // Keep the fields in step with changes made elsewhere (reopening a draft,
    // applying a suggestion) without stealing the caret while typing.
    if (!_titleFocus.hasFocus && draft.title != _syncedTitle) {
      _title.text = draft.title;
      _syncedTitle = draft.title;
    }
    if (draft.notes != _syncedNotes) {
      _notes.text = draft.notes;
      _syncedNotes = draft.notes;
    }

    final ds = context.r9;
    final card = Container(
      constraints: BoxConstraints(
        maxWidth: widget.mobile ? double.infinity : R9Size.composerWidth,
        maxHeight: widget.mobile
            ? MediaQuery.sizeOf(context).height * 0.92
            : MediaQuery.sizeOf(context).height * 0.86,
      ),
      decoration: BoxDecoration(
        color: ds.surface,
        borderRadius: widget.mobile
            ? BorderRadius.vertical(top: Radius.circular(ds.r(R9Size.r7)))
            : BorderRadius.circular(ds.r(R9Size.r6)),
        border: Border.all(color: ds.line),
        boxShadow: R9Shadows.two(context),
      ),
      child: Shortcuts(
        shortcuts: r9DismissShortcuts(ref),
        child: Actions(
          actions: {
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                if (isImeComposingActive()) return null;
                _minimize();
                return null;
              },
            ),
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = widget.mobile && constraints.maxHeight < 172;
              final scrollBody = Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _titleField(context, draft),
                  if (_voiceHint)
                    R9VoiceHint(
                      mobile: widget.mobile,
                      onDismiss: () => setState(() => _voiceHint = false),
                    ),
                  R9InlineTagRow(
                    controller: _title,
                    draftTitle: draft.title,
                    mobile: widget.mobile,
                    onTitleChanged: (value) {
                      _syncedTitle = value;
                      _notifier.setTitle(value);
                    },
                  ),
                  if (draft.suggestions.isNotEmpty)
                    _suggestions(context, draft),
                  _chips(context, draft),
                  if (draft.more) _more(context, draft),
                  _moreOptionsRow(context, draft),
                ],
              );
              if (widget.mobile && constraints.maxHeight < 136) {
                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _head(context, draft, compact: true),
                      scrollBody,
                      _foot(context, draft, compact: true),
                    ],
                  ),
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _head(context, draft, compact: compact),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: scrollBody,
                    ),
                  ),
                  _foot(context, draft, compact: compact),
                ],
              );
            },
          ),
        ),
      ),
    );

    if (!widget.mobile) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 0, 26, 14),
          child: card,
        ),
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: _minimize,
            child: Container(color: ds.scrim),
          ),
        ),
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: card,
          ),
        ),
      ],
    );
  }

  Widget _head(
    BuildContext context,
    R9ComposerDraft draft, {
    bool compact = false,
  }) {
    return Padding(
      // `.m-cdraft .cd-top{padding:2px 16px 6px}` on the phone. Desktop
      // `composer.js` leaves `.cd-top` flush (its 8px track radius then rubs the
      // card's 10px corner); we keep the same 12px gutter as `.cd-input` so the
      // track sits inside the radius.
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        compact ? 0 : (widget.mobile ? 2 : 8),
        widget.mobile ? 8 : 6,
        compact ? 0 : (widget.mobile ? 6 : 2),
      ),
      child: Row(
        children: [
          R9Segmented<R9ComposerKind>(
            value: draft.kind,
            onChanged: (kind) => _notifier.setKind(kind),
            options: [
              R9SegmentedOption(R9ComposerKind.todo, r9s.todo),
              R9SegmentedOption(R9ComposerKind.event, r9s.event),
            ],
          ),
          const Spacer(),
          R9IconButton(
            // composer.js `draftHTML`: `dots` collapsed, a chevron expanded.
            // The prototype draws a *down* chevron for both this and 收起创建器,
            // which reads as two identical controls; pointing this one up keeps
            // "collapse" distinct from "minimize".
            icon: draft.more ? Icons.expand_less : Icons.more_horiz,
            iconSize: draft.more ? 13 : 14,
            tooltip: draft.more ? r9s.fewerFields : r9s.moreFields,
            onPressed: () => _notifier.update((d) => d.copyWith(more: !d.more)),
          ),
          R9IconButton(
            icon: Icons.expand_more,
            iconSize: 13,
            tooltip: r9s.minimizeComposer,
            onPressed: _minimize,
          ),
          R9IconButton(
            icon: Icons.close,
            iconSize: 13,
            tooltip: r9s.discardDraftAction,
            onPressed: () => _confirmDiscard(context),
          ),
        ],
      ),
    );
  }

  Widget _titleField(BuildContext context, R9ComposerDraft draft) {
    final ds = context.r9;
    return Padding(
      // `.cd-input{padding:0 12px 9px}` / `.m-cdraft .cd-input{padding:0 16px 10px}`.
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        0,
        widget.mobile ? 16 : 12,
        widget.mobile ? 10 : 9,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _title,
              focusNode: _titleFocus,
              textInputAction: TextInputAction.done,
              style: R9Type.composerInput.copyWith(
                fontSize: widget.mobile ? 16 : 15,
                color: ds.ink,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                hintText: draft.isTodo
                    ? r9s.composerTodoHint
                    : r9s.composerEventHint,
                hintStyle: R9Type.composerInput.copyWith(
                  fontSize: widget.mobile ? 16 : 15,
                  color: ds.faint,
                  fontWeight: FontWeight.w400,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
              ),
              onChanged: (value) {
                _syncedTitle = value;
                _notifier.setTitle(value);
              },
              onSubmitted: (_) => _submit(),
            ),
          ),
          R9VoiceInputButton(onPressed: _toggleVoiceHint),
        ],
      ),
    );
  }

  /// Only reveals platform guidance and returns focus to the title field so
  /// the system keyboard / Win+H can type; it never records audio.
  void _toggleVoiceHint() {
    setState(() => _voiceHint = !_voiceHint);
    _titleFocus.requestFocus();
  }

  Widget _suggestions(BuildContext context, R9ComposerDraft draft) {
    final active = [
      for (final suggestion in draft.suggestions)
        if (suggestion.source == draft.title) suggestion,
    ];
    if (active.isEmpty) return const SizedBox.shrink();
    final ds = context.r9;
    final nlp = active.first.result;
    if (nlp.dateError != null || nlp.timeError != null || nlp.repeatError != null) {
      return Container(
        margin: EdgeInsets.symmetric(horizontal: widget.mobile ? 16 : 12),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: ds.warnSoft,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        ),
        child: Text(
          nlp.dateError != null
              ? r9s.nlpBadDate
              : nlp.timeError != null
              ? r9s.nlpBadTime
              : r9s.nlpBadRepeat,
          style: R9Type.micro.copyWith(color: ds.warn),
        ),
      );
    }
    return Container(
      margin: EdgeInsets.symmetric(horizontal: widget.mobile ? 16 : 12),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: ds.warnSoft,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 5,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(Icons.auto_awesome_outlined, size: 12, color: ds.warn),
          for (final suggestion in active)
            _suggestionButton(
              context,
              draft,
              suggestion,
              _suggestionTarget(suggestion),
            ),
        ],
      ),
    );
  }

  String _suggestionTarget(R9Suggestion suggestion) {
    final nlp = suggestion.result;
    if (suggestion.action == R9SuggestionAction.repeat) {
      return r9RepeatLabel(nlp.repeatRule);
    }
    final date = nlp.date;
    final parts = <String>[];
    if (date != null) {
      parts.add(r9RelativeDay(date, r9Day(DateTime.now())));
    }
    if (nlp.hasTime) {
      parts.add('${r9Two(nlp.hour!)}:${r9Two(nlp.minute ?? 0)}');
    }
    return parts.join(' ');
  }

  Widget _suggestionButton(
    BuildContext context,
    R9ComposerDraft draft,
    R9Suggestion suggestion,
    String label,
  ) {
    final ds = context.r9;
    final text = switch (suggestion.action) {
      R9SuggestionAction.due =>
        suggestion.replace ? r9s.nlpReplaceDue(label) : r9s.nlpSetDue(label),
      R9SuggestionAction.plan =>
        suggestion.replace ? r9s.nlpReplacePlan(label) : r9s.nlpSetPlan(label),
      R9SuggestionAction.eventTime =>
        suggestion.replace
            ? r9s.nlpReplaceEventTime(label)
            : r9s.nlpSetEventTime(label),
      R9SuggestionAction.repeat =>
        suggestion.replace ? r9s.nlpReplaceRepeat(label) : r9s.nlpSetRepeat(label),
      R9SuggestionAction.ignore => r9s.nlpIgnore,
    };
    return GestureDetector(
      onTap: () {
        if (suggestion.replace) {
          _confirmReplace(context, text, () {
            _notifier.applySuggestion(suggestion);
          });
          return;
        }
        _notifier.applySuggestion(suggestion);
      },
      child: Container(
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: ds.surface,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r2)),
          border: Border.all(color: ds.warn.withValues(alpha: 0.45)),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: R9Type.micro.copyWith(
            fontSize: 10.5,
            color: suggestion.action == R9SuggestionAction.ignore
                ? ds.muted
                : ds.ink2,
          ),
        ),
      ),
    );
  }

  Widget _chips(BuildContext context, R9ComposerDraft draft) {
    final chips = draft.more
        ? _fullChips(context, draft)
        : _simpleChips(context, draft);
    return Padding(
      // `.cd-chips{padding:0 12px 10px}` / mobile 16px gutters, `.chip` gap 5.
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        0,
        widget.mobile ? 16 : 12,
        10,
      ),
      child: Wrap(spacing: 5, runSpacing: 5, children: chips),
    );
  }

  /// L2: every field control. Values are always editable here.
  List<Widget> _fullChips(BuildContext context, R9ComposerDraft draft) {
    final tags = ref.watch(r9TagsProvider);
    final tagById = {for (final tag in tags) tag.id: tag};
    final l = R9EditorStrings.of(context);
    final chips = <Widget>[
      for (final id in draft.tags)
        if (tagById[id] != null)
          R9Chip(
            label: tagById[id]!.name,
            leading: R9Dot(color: r9ColorFromHex(tagById[id]!.color), size: 6),
            onRemove: () => _notifier.update(
              (d) => d.copyWith(tags: [...d.tags]..remove(id)),
            ),
          ),
      if (draft.appliedTemplateTitle != null)
        R9Chip(
          label: l.appliedTemplateLabel(draft.appliedTemplateTitle!),
          icon: Icons.bookmarks_outlined,
          onRemove: _notifier.clearAppliedTemplate,
        ),
    ];
    if (draft.isTodo) {
      chips.addAll([
        _deadlineChip(context, draft),
        _scheduleChip(context, draft),
        _priorityChip(draft),
        _repeatChip(context, draft),
      ]);
    } else {
      chips.addAll([
        _eventTimeChip(context, draft),
        _locationChip(context, draft),
        _repeatChip(context, draft),
      ]);
    }
    chips.add(_tagsPickerChip(context, draft));
    chips.add(_remindersChip(context, draft));
    chips.add(_attachmentsChip(draft));
    if (draft.fromSearch) chips.add(_fromSearchChip());
    return chips;
  }

  /// L1: only the three main chips (Todo: deadline, plan, reminder; Event:
  /// time, reminder). Any filled advanced field stays visible as a read-only
  /// summary chip that opens L2 (R12 §6.8 clause 6).
  List<Widget> _simpleChips(BuildContext context, R9ComposerDraft draft) {
    final chips = <Widget>[];
    if (draft.isTodo) {
      chips.add(_deadlineChip(context, draft));
      chips.add(_scheduleChip(context, draft));
    } else {
      chips.add(_eventTimeChip(context, draft));
    }
    chips.add(_remindersChip(context, draft));
    chips.addAll(_summaryChips(context, draft));
    if (draft.fromSearch) chips.add(_fromSearchChip());
    return chips;
  }

  List<Widget> _summaryChips(BuildContext context, R9ComposerDraft draft) {
    final l = R9EditorStrings.of(context);
    final chips = <Widget>[];
    if (draft.appliedTemplateTitle != null) {
      chips.add(
        _summaryChip(
          icon: Icons.bookmarks_outlined,
          label: l.appliedTemplateLabel(draft.appliedTemplateTitle!),
        ),
      );
    }
    if (draft.isTodo && draft.effortMinutes != null) {
      chips.add(
        _summaryChip(
          icon: Icons.schedule,
          label: '${l.effortTitle} ${l.effortText(draft.effortMinutes)}',
        ),
      );
    }
    if (draft.isTodo && draft.subtasks.isNotEmpty) {
      chips.add(
        _summaryChip(
          icon: Icons.checklist,
          label: l.templateSubtaskCount(draft.subtasks.length),
        ),
      );
    }
    if (draft.isTodo && draft.priority > 0) {
      chips.add(
        _summaryChip(
          icon: r9PriorityIcon(draft.priority),
          label: '${r9s.priority} ${r9PriorityLabel(draft.priority)}',
        ),
      );
    }
    if (draft.repeatRule != null) {
      chips.add(
        _summaryChip(
          icon: R9Icons.repeat,
          label: '${r9s.setRepeat} ${r9RepeatLabel(draft.repeatRule)}',
        ),
      );
    }
    if (draft.tags.isNotEmpty) {
      chips.add(
        _summaryChip(
          icon: Icons.sell_outlined,
          label: r9s.tagCount(draft.tags.length),
        ),
      );
    }
    if (draft.attachments.isNotEmpty) {
      chips.add(
        _summaryChip(
          icon: Icons.attach_file,
          label: r9s.attachmentCount(draft.attachments.length),
        ),
      );
    }
    if (draft.notes.trim().isNotEmpty) {
      chips.add(_summaryChip(icon: Icons.subject, label: r9s.notes));
    }
    if (draft.location.trim().isNotEmpty) {
      chips.add(
        _summaryChip(
          icon: Icons.place_outlined,
          label: '${r9s.setLocation} ${draft.location.trim()}',
        ),
      );
    }
    if (draft.calendarId != null) {
      final calendars = ref.watch(r9CalendarsProvider);
      if (calendars.isNotEmpty) {
        chips.add(
          _summaryChip(
            icon: Icons.folder_outlined,
            label:
                '${r9s.calendar} ${r9CalendarName(calendars, draft.calendarId)}',
          ),
        );
      }
    }
    return chips;
  }

  Widget _summaryChip({required IconData icon, required String label}) {
    return R9Chip(
      label: label,
      icon: icon,
      selected: false,
      onTap: () => _notifier.update((d) => d.copyWith(more: true)),
    );
  }

  Widget _deadlineChip(BuildContext context, R9ComposerDraft draft) {
    final due = draft.due;
    final dueLabel = due == null
        ? null
        : '${r9RelativeDay(due, r9Day(DateTime.now()))}'
              '${draft.dueHasTime ? ' ${r9Clock(due)}' : ''}';
    return R9Chip(
      label: dueLabel == null ? r9s.setDue : r9s.dueChip(dueLabel),
      icon: R9Icons.deadline,
      selected: due != null,
      onTap: () => _pickDue(context, draft),
    );
  }

  Widget _scheduleChip(BuildContext context, R9ComposerDraft draft) {
    final plan = draft.planStart;
    return R9Chip(
      label: plan == null
          ? r9s.scheduleTime
          : r9s.planChip(
              '${r9RelativeDay(plan, r9Day(DateTime.now()))} ${r9Clock(plan)}',
            ),
      icon: R9Icons.plan,
      selected: plan != null,
      onTap: () => _pickPlan(context, draft),
    );
  }

  Widget _priorityChip(R9ComposerDraft draft) {
    return PopupMenuButton<int>(
      tooltip: r9s.priority,
      onSelected: (value) => _notifier.update(
        (d) => d.copyWith(priority: value, manualPlan: d.manualPlan),
      ),
      itemBuilder: (context) => [
        PopupMenuItem(value: 0, height: 38, child: Text(r9s.noPriority)),
        PopupMenuItem(value: 1, height: 38, child: Text(r9s.low)),
        PopupMenuItem(value: 2, height: 38, child: Text(r9s.medium)),
        PopupMenuItem(value: 3, height: 38, child: Text(r9s.high)),
      ],
      child: R9Chip(
        // composer.js `draftChips`: the chip always names the current level —
        // `无优先级` / `低` / `中` / `高` — and wears the shared flag glyph.
        label: draft.priority == 0
            ? r9s.noPriority
            : r9PriorityLabel(draft.priority),
        icon: r9PriorityIcon(draft.priority),
        selected: draft.priority > 0,
        tone: draft.priority >= 3
            ? R9ChipTone.danger
            : draft.priority == 2
            ? R9ChipTone.warn
            : null,
      ),
    );
  }

  Widget _repeatChip(BuildContext context, R9ComposerDraft draft) {
    return R9Chip(
      label: draft.repeatRule == null
          ? r9s.setRepeat
          : r9RepeatLabel(draft.repeatRule),
      icon: R9Icons.repeat,
      selected: draft.repeatRule != null,
      onTap: () => _pickRepeat(context, draft),
    );
  }

  Widget _eventTimeChip(BuildContext context, R9ComposerDraft draft) {
    final start = draft.eventStart;
    final end = draft.eventEnd;
    final lastDay = end == null
        ? null
        : r9Day(end.subtract(const Duration(minutes: 1)));
    final timeLabel = draft.eventAllDay
        ? start == null
              ? r9s.allDay
              : lastDay != null && !r9SameDay(start, lastDay)
              ? r9s.allDayRange(
                  r9RelativeDay(start, r9Day(DateTime.now())),
                  r9Md(lastDay),
                )
              : '${r9RelativeDay(start, r9Day(DateTime.now()))} ${r9s.allDay}'
        : start == null || end == null
        ? r9s.noTime
        : '${r9RelativeDay(start, r9Day(DateTime.now()))} '
              '${r9Clock(start)}–${r9Clock(end)}'
              '${r9SameDay(start, end) ? '' : ' +1'}';
    return R9Chip(
      label: timeLabel,
      icon: R9Icons.event,
      selected: true,
      onTap: () => _pickEventTime(context, draft),
    );
  }

  Widget _locationChip(BuildContext context, R9ComposerDraft draft) {
    return R9Chip(
      label: draft.location.trim().isEmpty
          ? r9s.setLocation
          : draft.location.trim(),
      icon: Icons.place_outlined,
      selected: draft.location.trim().isNotEmpty,
      onTap: () => _pickLocation(context, draft),
    );
  }

  Widget _tagsPickerChip(BuildContext context, R9ComposerDraft draft) {
    return R9Chip(
      label: draft.tags.isEmpty ? r9s.setTags : r9s.tagCount(draft.tags.length),
      icon: Icons.sell_outlined,
      selected: draft.tags.isNotEmpty,
      onTap: () => _pickTags(context, draft),
    );
  }

  Widget _remindersChip(BuildContext context, R9ComposerDraft draft) {
    return R9Chip(
      label: draft.reminders.isEmpty
          ? r9s.setReminders
          : r9s.reminderCount(draft.reminders.length),
      icon: R9Icons.reminder,
      selected: draft.reminders.isNotEmpty,
      onTap: () => _pickReminders(context, draft),
    );
  }

  Widget _attachmentsChip(R9ComposerDraft draft) {
    return R9Chip(
      label: draft.attachments.isEmpty
          ? r9s.setAttachments
          : r9s.attachmentCount(draft.attachments.length),
      icon: Icons.attach_file,
      selected: draft.attachments.isNotEmpty,
      onTap: () => _addAttachment(draft),
    );
  }

  Widget _fromSearchChip() {
    return R9Chip(label: r9s.fromSearch, icon: Icons.search, selected: true);
  }

  /// L1/L2 display toggle. Collapsing only hides the「更多」area; values stay
  /// on the Draft untouched (R12 §6.8 clause 7).
  Widget _moreOptionsRow(BuildContext context, R9ComposerDraft draft) {
    final ds = context.r9;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 8 : 4,
        0,
        widget.mobile ? 8 : 4,
        0,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            foregroundColor: ds.ink2,
          ),
          onPressed: () => _notifier.update((d) => d.copyWith(more: !d.more)),
          child: Text(
            draft.more ? r9s.collapseMore : r9s.moreOptions,
            style: R9Type.meta.copyWith(
              color: ds.ink2,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _more(BuildContext context, R9ComposerDraft draft) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final calendars = ref.watch(r9CalendarsProvider);
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        widget.mobile ? 10 : 8,
        widget.mobile ? 16 : 12,
        widget.mobile ? 2 : 4,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // `.cd-more{display:flex;flex-direction:column;gap:9px}`.
        spacing: 9,
        children: [
          _moreRow(
            context,
            icon: Icons.folder_outlined,
            label: r9s.calendar,
            // composer.js `moreRows`: `日历 · [swatch name 默认 chevron]`. The
            // value is a link, so it carries the accent ink; the calendar lives
            // only here — the chip row never draws one.
            child: Builder(
              builder: (context) {
                final effectiveId = calendars.isEmpty
                    ? draft.calendarId
                    : draft.calendarId ?? _defaultCalendarId(calendars);
                final defaultId = calendars.isEmpty
                    ? null
                    : _defaultCalendarId(calendars);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: ds.surface,
                        shape: BoxShape.circle,
                        border: Border.all(color: ds.line),
                      ),
                      child: R9Dot(
                        color: r9CalendarColor(calendars, effectiveId, context),
                        size: 6,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      r9CalendarName(calendars, effectiveId),
                      style: R9Type.micro.copyWith(
                        fontSize: 12,
                        color: ds.primary,
                      ),
                    ),
                    if (effectiveId == defaultId) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: ds.primarySoft,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          r9s.defaultBadge,
                          style: R9Type.micro.copyWith(
                            fontSize: 9.5,
                            color: ds.primary,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    Icon(Icons.chevron_right, size: 11, color: ds.primary),
                  ],
                );
              },
            ),
            onTap: () => _pickCalendar(context, draft),
          ),
          if (draft.isTodo)
            _moreRow(
              context,
              // `moreRows` draws the shared flag glyph so priority reads the
              // same here as it does in a list row or the detail pane.
              icon: R9Icons.priority,
              label: r9s.priority,
              // `.seg-mini`: 24px segments at 11px, no thumb shadow.
              child: R9Segmented<int>(
                value: draft.priority,
                mini: true,
                onChanged: (value) =>
                    _notifier.update((d) => d.copyWith(priority: value)),
                options: [
                  R9SegmentedOption(0, r9s.none),
                  R9SegmentedOption(
                    1,
                    r9s.low,
                    tone: (c) => r9PriorityTone(c, 1),
                  ),
                  R9SegmentedOption(
                    2,
                    r9s.medium,
                    tone: (c) => r9PriorityTone(c, 2),
                  ),
                  R9SegmentedOption(
                    3,
                    r9s.high,
                    tone: (c) => r9PriorityTone(c, 3),
                  ),
                ],
              ),
            ),
          if (draft.isTodo) ...[
            _moreRow(
              context,
              icon: Icons.bookmarks_outlined,
              label: l.templateLabel,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      draft.appliedTemplateTitle ?? l.fromTemplate,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.micro.copyWith(
                        fontSize: 12,
                        color: ds.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right, size: 11, color: ds.primary),
                ],
              ),
              onTap: () => _pickTemplate(context, draft),
            ),
            _moreRow(
              context,
              icon: Icons.bookmark_add_outlined,
              label: l.save,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    l.saveAsTemplate,
                    style: R9Type.micro.copyWith(
                      fontSize: 12,
                      color: ds.primary,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right, size: 11, color: ds.primary),
                ],
              ),
              onTap: () => _saveTemplate(context, draft),
            ),
            _moreRow(
              context,
              icon: Icons.schedule,
              label: l.effortRowLabel,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      l.effortText(draft.effortMinutes),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.micro.copyWith(
                        fontSize: 12,
                        color: ds.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right, size: 11, color: ds.primary),
                ],
              ),
              onTap: () => _pickEffort(context, draft),
            ),
            _moreRow(
              context,
              icon: Icons.checklist,
              label: l.subtasks,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      draft.subtasks.isEmpty
                          ? l.addSubtask
                          : l.templateSubtaskCount(draft.subtasks.length),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.micro.copyWith(
                        fontSize: 12,
                        color: ds.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.chevron_right, size: 11, color: ds.primary),
                ],
              ),
              onTap: () => _editSubtasks(context, draft),
            ),
          ],
          Padding(
            // `.mrow.col` only adds 2px above its key; the 9px column gap
            // already separates it from the priority row.
            padding: const EdgeInsets.only(top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // `moreRows` uses the framed `note` glyph.
                    Icon(
                      Icons.sticky_note_2_outlined,
                      size: 12,
                      color: ds.faint,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      r9s.notes,
                      style: R9Type.micro.copyWith(color: ds.muted),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                // `.mrow.col textarea`: a bordered writing surface, not a bare field.
                Container(
                  decoration: BoxDecoration(
                    color: ds.surface,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                    border: Border.all(color: ds.lineSoft),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 1,
                  ),
                  child: TextField(
                    controller: _notes,
                    maxLines: 3,
                    minLines: 2,
                    style: R9Type.fieldLabel.copyWith(
                      fontSize: 12.5,
                      color: ds.ink,
                    ),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      hintText: r9s.composerNotesHint,
                      hintStyle: R9Type.fieldLabel.copyWith(
                        fontSize: 12.5,
                        color: ds.faint,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                    ),
                    onChanged: (value) {
                      _syncedNotes = value;
                      _notifier.update((d) => d.copyWith(notes: value));
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _moreRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Widget child,
    VoidCallback? onTap,
  }) {
    final ds = context.r9;
    // `.mrow`: min-height 34, 8px gap, an 11px muted key in a 64px column.
    final row = Container(
      constraints: const BoxConstraints(minHeight: 34),
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 12, color: ds.muted),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: R9Type.micro.copyWith(fontSize: 11, color: ds.muted),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          child,
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }

  Widget _foot(
    BuildContext context,
    R9ComposerDraft draft, {
    bool compact = false,
  }) {
    final ds = context.r9;
    final bottomSafe = compact || MediaQuery.viewInsetsOf(context).bottom > 0
        ? 0.0
        : MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        compact ? 4 : (widget.mobile ? 10 : 9),
        widget.mobile ? 16 : 12,
        compact ? 4 : (widget.mobile ? 10 + bottomSafe : 9),
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              draft.isTodo
                  ? r9s.composerTodoFootHint
                  : r9s.composerEventFootHint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.hint.copyWith(color: ds.faint),
            ),
          ),
          const SizedBox(width: 8),
          // `.cd-foot .btn.sm`: 28px tall, 9px side padding. The phone sheet
          // lifts the two actions to 40px (`.m-cdraft .cd-foot .btn`).
          R9Button(
            label: r9s.cancel,
            variant: R9ButtonVariant.ghost,
            small: !widget.mobile,
            tall: widget.mobile,
            onPressed: _minimize,
          ),
          const SizedBox(width: 8),
          R9Button(
            label: _submitting
                ? r9s.adding
                : (draft.isTodo ? r9s.createTodoAction : r9s.createEventAction),
            variant: R9ButtonVariant.primary,
            small: !widget.mobile,
            tall: widget.mobile,
            onPressed: _submitting ? null : _submit,
          ),
        ],
      ),
    );
  }

  // ── Field pickers ──────────────────────────────────────────────────────

  Future<void> _pickDue(BuildContext context, R9ComposerDraft draft) async {
    final value = await showR9DuePicker(
      context,
      initial: R9DueValue(draft.due, draft.dueHasTime),
      base: r9Day(DateTime.now()),
    );
    if (value == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(
        due: value.date,
        dueHasTime: value.hasTime,
        manualDue: true,
      ),
    );
    _notifier.refreshSuggestions();
  }

  Future<void> _pickPlan(BuildContext context, R9ComposerDraft draft) async {
    final value = await showR9SchedulePicker(
      context,
      ref,
      date: draft.planDate ?? r9Day(DateTime.now()),
      start: draft.planStart,
      end: draft.planEnd,
    );
    if (value == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(
        planDate: value.date,
        planStart: value.start,
        planEnd: value.end,
        manualPlan: true,
      ),
    );
    _notifier.refreshSuggestions();
  }

  Future<void> _pickEventTime(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final now = DateTime.now();
    final value = await showR9EventTimePicker(
      context,
      start: draft.eventStart ?? now,
      end: draft.eventEnd ?? now.add(const Duration(hours: 1)),
      allDay: draft.eventAllDay,
      base: now,
    );
    if (value == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(
        eventStart: value.start,
        eventEnd: value.end,
        eventAllDay: value.allDay,
        manualEventTime: true,
      ),
    );
    _notifier.refreshSuggestions();
  }

  Future<void> _pickRepeat(BuildContext context, R9ComposerDraft draft) async {
    final anchor = draft.isTodo
        ? (draft.due ?? r9Day(DateTime.now()))
        : (draft.eventStart ?? DateTime.now());
    final dateOnly = draft.isTodo ? !draft.dueHasTime : false;
    final result = await showR9RepeatEditor(
      context,
      initial: R9RepeatDraft.fromRule(draft.repeatRule, fallbackStart: anchor),
      anchor: anchor,
      dateOnly: dateOnly,
      lockUnsupported: false,
    );
    if (result == null || !mounted) return;
    final rule = result.draft.toRrule(
      valueType: dateOnly
          ? RecurrenceValueType.date
          : RecurrenceValueType.dateTime,
      anchor: anchor,
    );
    _notifier.update((d) => d.copyWith(repeatRule: rule));
  }

  Future<void> _pickTags(BuildContext context, R9ComposerDraft draft) async {
    final picked = await showR9TagEditor(
      context,
      ref,
      initial: draft.tags.toSet(),
    );
    if (picked == null || !mounted) return;
    _notifier.update((d) => d.copyWith(tags: picked.toList()));
  }

  Future<void> _pickReminders(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final anchor = draft.isTodo
        ? (draft.due != null && draft.dueHasTime ? draft.due : null)
        : draft.eventStart;
    final result = await showR9ReminderEditor(
      context,
      initial: [
        for (final time in draft.reminders) R9ReminderDraft(triggerTime: time),
      ],
      anchor: anchor,
    );
    if (result == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(reminders: [for (final r in result) r.triggerTime]),
    );
  }

  Future<void> _addAttachment(R9ComposerDraft draft) async {
    try {
      final picked = await r9PickAttachmentDraft();
      if (picked == null || !mounted) return;
      _notifier.update(
        (d) => d.copyWith(
          attachments: [
            ...d.attachments,
            R9ComposerAttachment(
              fileName: picked.fileName,
              mimeType: picked.mimeType,
              fileSize: picked.fileSize,
              bytes: picked.bytes,
              sourcePath: picked.sourcePath,
            ),
          ],
        ),
      );
    } catch (error) {
      debugPrint('r9 composer: attach failed: $error');
      if (!mounted) return;
      final message = R9EditorStrings.of(context).filePickFailed;
      if (mounted) _toast(context, message);
    }
  }

  Future<void> _pickTemplate(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    await showR9TemplatePickerSheet(
      context,
      ref,
      onPick: (template) {
        _applyTemplate(context, template);
      },
      onManage: () {
        ref
            .read(r9ComposerReturnSectionProvider.notifier)
            .mark(R9SettingsSection.templates.name);
        ref.read(r9ComposerOpenProvider.notifier).state = false;
        ref
            .read(r9WorkspaceProvider.notifier)
            .openOverlay(
              R9Overlay.settings,
              settingsSection: R9SettingsSection.templates.name,
            );
      },
    );
  }

  Future<void> _applyTemplate(
    BuildContext context,
    TodoTemplate template,
  ) async {
    final current = ref.read(r9ComposerProvider);
    if (current == null || !current.isTodo) return;
    final l = R9EditorStrings.of(context);
    final templateNotes = template.notes ?? '';
    final titleDiffers =
        current.title.trim().isNotEmpty &&
        current.title.trim() != template.title.trim();
    final notesDiffer =
        current.notes.trim().isNotEmpty &&
        current.notes.trim() != templateNotes.trim();
    if (titleDiffers || notesDiffer) {
      final confirmed = await r9Confirm(
        context,
        title: l.confirmApplyTemplateTitle,
        body: l.confirmApplyTemplateBody(template.title),
        confirmLabel: l.applyTemplateAction,
        cancelLabel: l.cancel,
      );
      if (!confirmed || !context.mounted) return;
    }
    final tags = ref.read(r9TagsProvider);
    final tagIdByName = {for (final tag in tags) tag.name: tag.id};
    final tagIds = <int>[];
    for (final name in decodeTemplateTags(template.tagsJson)) {
      final id = tagIdByName[name];
      if (id != null && !tagIds.contains(id)) tagIds.add(id);
    }
    final calendars = ref.read(r9CalendarsProvider);
    final rawCalendarId = template.calendarId;
    int? resolvedCalendarId;
    if (rawCalendarId != null && calendars.containsKey(rawCalendarId)) {
      resolvedCalendarId = rawCalendarId;
    } else if (calendars.isNotEmpty) {
      resolvedCalendarId = _defaultCalendarId(calendars);
    }
    final subtasks = [
      for (final s in decodeTemplateSubtasks(template.subtasksJson))
        R9DraftSubtask(
          title: s.title,
          priority: s.priority,
          effortMinutes: s.effortMinutes,
        ),
    ];
    _notifier.applyTemplate(
      title: template.title,
      notes: template.notes,
      priority: template.priority,
      effortMinutes: normalizeEffortMinutes(template.effortMinutes),
      calendarId: resolvedCalendarId,
      tagIds: tagIds,
      subtasks: subtasks,
      templateId: template.id,
      templateTitle: template.title,
    );
    final applied = ref.read(r9ComposerProvider);
    if (applied != null) {
      _title.value = TextEditingValue(
        text: applied.title,
        selection: TextSelection.collapsed(offset: applied.title.length),
      );
      _syncedTitle = applied.title;
      _notes.text = applied.notes;
      _syncedNotes = applied.notes;
    }
    if (context.mounted) _toast(context, l.templateApplied(template.title));
  }

  Future<void> _saveTemplate(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final l = R9EditorStrings.of(context);
    final result = await showR9SaveTemplateDialog(
      context,
      ref,
      draft: draft,
      appliedTemplateId: draft.appliedTemplateId,
      appliedTemplateTitle: draft.appliedTemplateTitle,
    );
    if (result == null ||
        result.choice == R9SaveTemplateChoice.cancel ||
        !context.mounted) {
      return;
    }
    final name = result.title.trim();
    if (name.isEmpty) return;
    final tags = ref.read(r9TagsProvider);
    final tagNameById = {for (final tag in tags) tag.id: tag.name};
    final tagNames = [
      for (final id in draft.tags)
        if (tagNameById[id] != null) tagNameById[id]!,
    ];
    final subtasks = <TodoTemplateSubtask>[
      for (final s in draft.subtasks)
        if (s.title.trim().isNotEmpty)
          TodoTemplateSubtask(
            title: s.title.trim(),
            priority: s.priority,
            effortMinutes: normalizeEffortMinutes(s.effortMinutes),
          ),
    ];
    final notes = draft.notes.trim().isEmpty ? null : draft.notes;
    try {
      if (result.choice == R9SaveTemplateChoice.updateExisting &&
          draft.appliedTemplateId != null) {
        await ref.read(updateTodoTemplateProvider)(
          draft.appliedTemplateId!,
          title: name,
          notes: notes,
          priority: draft.priority,
          effortMinutes: normalizeEffortMinutes(draft.effortMinutes),
          calendarId: draft.calendarId,
          tagNames: tagNames,
          subtasks: subtasks,
        );
        _notifier.update((d) => d.copyWith(appliedTemplateTitle: name));
        if (context.mounted) _toast(context, l.templateUpdated(name));
      } else {
        final id = await ref.read(createTodoTemplateProvider)(
          title: name,
          notes: notes,
          priority: draft.priority,
          effortMinutes: normalizeEffortMinutes(draft.effortMinutes),
          calendarId: draft.calendarId,
          tagNames: tagNames,
          subtasks: subtasks,
        );
        _notifier.update(
          (d) => d.copyWith(appliedTemplateId: id, appliedTemplateTitle: name),
        );
        if (context.mounted) _toast(context, l.templateSaved(name));
      }
    } catch (error) {
      debugPrint('r9 composer: save template failed: $error');
      if (context.mounted) _toast(context, l.templateSaveFailed);
    }
  }

  Future<void> _pickEffort(BuildContext context, R9ComposerDraft draft) async {
    final picked = await showR9EffortPicker(
      context,
      initial: draft.effortMinutes,
    );
    if (picked == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(effortMinutes: picked == 0 ? null : picked),
    );
  }

  Future<void> _editSubtasks(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final result = await showR9DraftSubtaskSheet(
      context,
      initial: draft.subtasks,
    );
    if (result == null || !mounted) return;
    _notifier.update((d) => d.copyWith(subtasks: result));
  }

  Future<void> _pickCalendar(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final calendars = ref.read(r9CalendarsProvider);
    final picked = await showR9CalendarPicker(
      context,
      ref,
      selected:
          draft.calendarId ??
          (calendars.isEmpty ? null : _defaultCalendarId(calendars)),
    );
    if (picked == null || !mounted) return;
    _notifier.update(
      (d) => d.copyWith(calendarId: picked, manualCalendar: true),
    );
  }

  Future<void> _pickLocation(
    BuildContext context,
    R9ComposerDraft draft,
  ) async {
    final controller = TextEditingController(text: draft.location);
    final value = await showDialog<String>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      barrierColor: context.r9.scrim,
      builder: (dialogContext) {
        final ds = dialogContext.r9;
        return AlertDialog(
          backgroundColor: ds.surface,
          title: Text(r9s.setLocation, style: R9Type.sheetTitle),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: R9Type.fieldValue.copyWith(color: ds.ink),
            decoration: InputDecoration(hintText: r9s.setLocation),
            onSubmitted: (text) => Navigator.of(dialogContext).pop(text),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(r9s.cancel),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: Text(r9s.apply),
            ),
          ],
        );
      },
    );
    controller.dispose();
    if (value == null || !mounted) return;
    _notifier.update((d) => d.copyWith(location: value.trim()));
  }

  // ── Close / discard ────────────────────────────────────────────────────

  void _minimize() {
    // Minimizing hides the surface and keeps the draft, exactly like the
    // prototype's chevron: the bar then offers "continue draft".
    ref.read(r9ComposerOpenProvider.notifier).state = false;
    _returnToSearchIfNeeded();
  }

  /// S35: a draft Search opened came from a live query. Closing it (minimize or
  /// discard) returns to that exact Search — query, selection and scroll —
  /// instead of leaving the user in a workspace they never chose.
  void _returnToSearchIfNeeded() {
    final draft = ref.read(r9ComposerProvider);
    if (draft == null || !draft.fromSearch) return;
    if (!ref.read(r9SearchProvider).returnPending) return;
    ref.read(r9WorkspaceProvider.notifier).reopenSearch();
  }

  Future<void> _confirmDiscard(BuildContext context) async {
    final draft = ref.read(r9ComposerProvider);
    if (draft == null) return;
    if (!draft.hasContent) {
      _discard();
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      barrierColor: context.r9.scrim,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.r9.surface,
        title: Text(r9s.discardConfirmTitle, style: R9Type.sheetTitle),
        content: Text(
          r9s.discardConfirmBody,
          style: R9Type.body.copyWith(color: dialogContext.r9.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(r9s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(
              r9s.discardDraftAction,
              style: TextStyle(color: dialogContext.r9.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) _discard();
  }

  void _discard() {
    final fromSearch = ref.read(r9ComposerProvider)?.fromSearch ?? false;
    ref.read(r9ComposerProvider.notifier).close();
    ref.read(r9ComposerOpenProvider.notifier).state = false;
    if (fromSearch && ref.read(r9SearchProvider).returnPending) {
      ref.read(r9WorkspaceProvider.notifier).reopenSearch();
    }
    _toast(context, r9s.draftDiscarded);
  }

  Future<void> _confirmReplace(
    BuildContext context,
    String label,
    VoidCallback apply,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      barrierColor: context.r9.scrim,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: dialogContext.r9.surface,
        title: Text(r9s.discardConfirmTitle, style: R9Type.sheetTitle),
        content: Text(
          label,
          style: R9Type.body.copyWith(color: dialogContext.r9.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(r9s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(r9s.apply),
          ),
        ],
      ),
    );
    if (confirmed == true) apply();
  }

  // ── Write ──────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    final draft = ref.read(r9ComposerProvider);
    if (draft == null || _submitting) return;
    if (draft.title.trim().isEmpty) {
      _toast(context, r9s.composerTitleRequired);
      _titleFocus.requestFocus();
      return;
    }
    setState(() => _submitting = true);
    try {
      final result = await submitR9ComposerDraft(
        context: context,
        ref: ref,
        draft: draft,
      );
      if (!mounted) return;
      final failure = result.failure;
      switch (failure) {
        case null:
          final created = result.created!;
          // The composer surface unmounts the moment the draft closes, so
          // capture the workspace notifier before that: the toast's action
          // outlives this widget and must not read a disposed `ref`.
          final workspace = ref.read(r9WorkspaceProvider.notifier);
          final deleteTodo = ref.read(deleteTodoProvider);
          final deleteEvent = ref.read(deleteEventProvider);
          final undoLabel = R9EditorStrings.of(context).undo;
          ref.read(r9ComposerProvider.notifier).close();
          ref.read(r9ComposerOpenProvider.notifier).state = false;
          _toast(
            context,
            created.planDropped
                ? '${r9s.added(created.title)} · ${r9s.planOutsideRule}'
                : r9s.added(created.title),
            actions: [
              SnackBarAction(
                label: undoLabel,
                onPressed: () => created.isTodo
                    ? deleteTodo(created.id)
                    : deleteEvent(created.id),
              ),
              SnackBarAction(
                label: r9s.viewAction,
                onPressed: () => created.isTodo
                    ? workspace.openTodo(created.id)
                    : workspace.openEvent(created.id),
              ),
            ],
          );
        case R9ComposerSubmitFailure.titleRequired:
          _toast(context, r9s.composerTitleRequired);
          _titleFocus.requestFocus();
        case R9ComposerSubmitFailure.noCalendar:
          final workspace = ref.read(r9WorkspaceProvider.notifier);
          final composerOpen = ref.read(r9ComposerOpenProvider.notifier);
          final zh = Localizations.localeOf(context).languageCode == 'zh';
          _toast(
            context,
            r9s.noCalendarYet,
            action: SnackBarAction(
              label: zh ? '管理日历' : 'Manage calendars',
              onPressed: () {
                composerOpen.state = false;
                workspace.openOverlay(
                  R9Overlay.settings,
                  settingsSection: R9SettingsSection.calendar.name,
                );
              },
            ),
          );
        case R9ComposerSubmitFailure.eventEndAfterStart:
          _toast(context, r9s.eventEndAfterStart);
        case R9ComposerSubmitFailure.reminderInPast:
          _toast(context, r9s.reminderInPast);
        case R9ComposerSubmitFailure.invalidRecurrence:
          final zh = Localizations.localeOf(context).languageCode == 'zh';
          _toast(
            context,
            zh
                ? '重复规则无效，请调整后再保存'
                : 'The repeat rule is invalid. Adjust it before saving.',
          );
        case R9ComposerSubmitFailure.cancelled:
          break;
        case R9ComposerSubmitFailure.writeFailed:
          final err = result.error;
          final zh = Localizations.localeOf(context).languageCode == 'zh';
          String? domainMsg;
          if (err is ArgumentError) {
            final msg = '${err.message ?? err}';
            if (msg.contains('startDate cannot be after dueDate')) {
              domainMsg = zh
                  ? '开始日期不能晚于截止日期。'
                  : 'Start cannot be after the due date.';
            } else if (msg.contains("subtask must stay in its parent's space")) {
              domainMsg = zh
                  ? '子任务必须与父任务保持在同一空间。'
                  : 'A subtask must stay in its parent\'s space.';
            }
          } else if (err is StateError &&
              err.message.contains('Recurring Todo creation requires')) {
            domainMsg = zh
                ? '重复规则不完整，请调整重复设置后再保存。'
                : 'The repeat rule is incomplete. Adjust it before saving.';
          }
          _toast(context, domainMsg ?? r9s.saveFailed(err ?? ''));
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  int? _defaultCalendarId(Map<int, Calendar> calendars) =>
      resolveDefaultCalendar(calendars.values)?.id;

  void _toast(
    BuildContext context,
    String message, {
    SnackBarAction? action,
    List<SnackBarAction> actions = const [],
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    final allActions = <SnackBarAction>[
      if (action != null) action,
      ...actions,
    ];
    messenger?.showR9SnackBar(
      SnackBar(
        content: allActions.length > 1
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(child: Text(message)),
                  for (final item in allActions)
                    TextButton(
                      onPressed: item.onPressed,
                      child: Text(item.label),
                    ),
                ],
              )
            : Text(message),
        // SnackBar.action accepts only one SnackBarAction; multiple actions
        // live inside content so both Undo and View stay reachable. The
        // close affordance follows the actionable window: with the actions
        // inline there is no `action` for the snackbar to infer it from.
        action: allActions.length == 1 ? allActions.single : null,
        showCloseIcon: allActions.length > 1 ? true : null,
        behavior: SnackBarBehavior.floating,
        duration: allActions.isNotEmpty
            ? const Duration(seconds: 6)
            : const Duration(seconds: 2),
      ),
    );
  }
}
