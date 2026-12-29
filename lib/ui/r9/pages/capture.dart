import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart' show DsColors;
import '../../../domain/providers/events_provider.dart';
import '../../../domain/providers/home_widget_provider.dart';
import '../../../domain/providers/shortcuts_provider.dart';
import '../../../domain/providers/todos_provider.dart';
import '../../../infrastructure/platform/desktop_shell_service.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../composer_draft.dart';
import '../composer_submit.dart';
import '../feedback.dart';
import '../format.dart';
import '../inline_tag_row.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import '../voice_input.dart';
import 'settings/settings_common.dart';

/// R12 §6.8 L0 极速捕获. It is a deliberately minimal projection of the one
/// Draft: a read-only landing label, one focused title field, an optional NLP
/// hint, save, and "more options". It never shows the full Composer's chips.
/// Success closes immediately and refreshes widgets; failure keeps the input
/// and offers an inline retry.
class R9CaptureSurface extends ConsumerStatefulWidget {
  const R9CaptureSurface({
    super.key,
    required this.mobile,
    this.compact = false,
  }) : assert(!compact || !mobile);

  final bool mobile;

  /// True inside the Windows compact L0 window: the card fills the 420×180
  /// window edge to edge with no scrim, the header drags the window, and the
  /// footer stays pinned so save is always reachable.
  final bool compact;

  @override
  ConsumerState<R9CaptureSurface> createState() => _R9CaptureSurfaceState();
}

class _R9CaptureSurfaceState extends ConsumerState<R9CaptureSurface> {
  final _title = TextEditingController();
  final _titleFocus = FocusNode();
  bool _submitting = false;
  bool _voiceHint = false;
  bool _noCalendarError = false;
  String? _error;
  String? _syncedTitle;

  R9ComposerNotifier get _notifier => ref.read(r9ComposerProvider.notifier);

  @override
  void initState() {
    super.initState();
    final draft = ref.read(r9ComposerProvider);
    final initialTitle = draft?.title ?? '';
    _title.value = TextEditingValue(
      text: initialTitle,
      selection: TextSelection.collapsed(offset: initialTitle.length),
    );
    _syncedTitle = _title.text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _titleFocus.requestFocus();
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
    _titleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(r9ComposerProvider);
    if (draft == null) return const SizedBox.shrink();
    if (!_titleFocus.hasFocus && draft.title != _syncedTitle) {
      _title.text = draft.title;
      _syncedTitle = draft.title;
    }
    final ds = context.r9;
    if (widget.compact) return _compact(context, draft, ds);
    final card = Container(
      constraints: BoxConstraints(
        maxWidth: widget.mobile ? double.infinity : 420,
        maxHeight: widget.mobile
            ? MediaQuery.sizeOf(context).height * 0.92
            : double.infinity,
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
                _cancel();
                return null;
              },
            ),
          },
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _head(context),
                if (draft.captureResumed) _resumeDraft(context),
                _landing(context, draft),
                _titleField(context),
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
                if (_nlpSuggestions(draft).isNotEmpty)
                  _nlpHint(context, draft, _nlpSuggestions(draft)),
                if (_error != null) _errorRow(context, _error!),
                _foot(context),
              ],
            ),
          ),
        ),
      ),
    );

    if (!widget.mobile) {
      return Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: _cancel,
              child: Container(color: ds.scrim),
            ),
          ),
          Align(
            alignment: Alignment.center,
            child: Padding(padding: const EdgeInsets.all(24), child: card),
          ),
        ],
      );
    }
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: _cancel,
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

  Widget _compact(BuildContext context, R9ComposerDraft draft, DsColors ds) {
    final suggestions = _nlpSuggestions(draft);
    return Material(
      color: ds.surface,
      shape: RoundedRectangleBorder(side: BorderSide(color: ds.line)),
      clipBehavior: Clip.antiAlias,
      child: Shortcuts(
        shortcuts: r9DismissShortcuts(ref),
        child: Actions(
          actions: {
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                if (isImeComposingActive()) return null;
                _cancel();
                return null;
              },
            ),
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _compactHead(context),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (draft.captureResumed) _resumeDraft(context),
                      _landing(context, draft),
                      _titleField(context),
                      if (_voiceHint)
                        R9VoiceHint(
                          mobile: widget.mobile,
                          onDismiss: () => setState(() => _voiceHint = false),
                        ),
                      if (suggestions.isNotEmpty)
                        _nlpHint(context, draft, suggestions),
                      if (_error != null) _errorRow(context, _error!),
                    ],
                  ),
                ),
              ),
              _foot(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _compactHead(BuildContext context) {
    final ds = context.r9;
    final shell = ref.read(desktopShellServiceProvider);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => unawaited(shell.beginCaptureDrag()),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 2, 6, 0),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                r9s.captureTitle,
                style: R9Type.sheetTitle.copyWith(fontSize: 15, color: ds.ink),
              ),
            ),
            R9IconButton(
              icon: Icons.close,
              iconSize: 14,
              size: 36,
              tooltip: r9s.close,
              onPressed: _cancel,
            ),
          ],
        ),
      ),
    );
  }

  Widget _head(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        widget.mobile ? 2 : 8,
        widget.mobile ? 8 : 6,
        2,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              r9s.captureTitle,
              style: R9Type.sheetTitle.copyWith(color: ds.ink),
            ),
          ),
          R9IconButton(
            icon: Icons.close,
            iconSize: 14,
            tooltip: r9s.close,
            onPressed: _cancel,
          ),
        ],
      ),
    );
  }

  Widget _resumeDraft(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.mobile ? 16 : 12),
      child: Semantics(
        button: true,
        label: r9s.captureContinueDraft,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: _continueDraft,
            borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Icon(Icons.edit_note, size: 15, color: ds.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      r9s.captureContinueDraft,
                      style: R9Type.meta.copyWith(color: ds.primary),
                    ),
                  ),
                  Icon(Icons.chevron_right, size: 15, color: ds.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _landing(BuildContext context, R9ComposerDraft draft) {
    final ds = context.r9;
    final label = _landingLabel(draft);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        2,
        widget.mobile ? 16 : 12,
        8,
      ),
      child: Semantics(
        container: true,
        label: '${r9s.captureLandingLabel} $label',
        child: ExcludeSemantics(
          child: Row(
            children: [
              Text(
                '${r9s.captureLandingLabel}：',
                style: R9Type.micro.copyWith(color: ds.muted),
              ),
              Flexible(
                child: Text(
                  label,
                  style: R9Type.meta.copyWith(
                    color: ds.ink2,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _landingLabel(R9ComposerDraft draft) {
    final date = draft.captureDate;
    if (date == null) return r9s.unplanned;
    final today = r9Day(DateTime.now());
    if (r9SameDay(date, today)) return r9s.captureLandingToday(r9Md(today));
    return r9s.captureLandingSelected(r9Md(date));
  }

  Widget _titleField(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        0,
        widget.mobile ? 16 : 12,
        6,
      ),
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _title,
                focusNode: _titleFocus,
                autofocus: true,
                maxLines: 1,
                textInputAction: TextInputAction.done,
                style: R9Type.composerInput.copyWith(
                  fontSize: widget.mobile ? 16 : 15,
                  color: ds.ink,
                ),
                decoration: InputDecoration(
                  isCollapsed: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  hintText: r9s.composerTodoHint,
                  hintStyle: R9Type.composerInput.copyWith(
                    fontSize: widget.mobile ? 16 : 15,
                    color: ds.faint,
                  ),
                  border: InputBorder.none,
                ),
                onChanged: (value) {
                  _syncedTitle = value;
                  _notifier.setTitle(value);
                },
                onSubmitted: (_) => _submit(),
              ),
            ),
            R9VoiceInputButton(
              compact: widget.compact,
              onPressed: _toggleVoiceHint,
            ),
          ],
        ),
      ),
    );
  }

  /// Only reveals platform guidance and returns focus to the title field so
  /// the system keyboard / Win+H can type; it never records audio.
  void _toggleVoiceHint() {
    setState(() => _voiceHint = !_voiceHint);
    _titleFocus.requestFocus();
  }

  List<R9Suggestion> _nlpSuggestions(R9ComposerDraft draft) {
    final active = [
      for (final suggestion in draft.suggestions)
        if (suggestion.source == draft.title) suggestion,
    ];
    if (active.isEmpty) return const [];
    final nlp = active.first.result;
    if (nlp.dateError != null || nlp.timeError != null || nlp.repeatError != null) {
      return const [];
    }
    if (!nlp.isUsable) return const [];
    // L0 stays one-tap: the primary reading as a deadline, plus a repeat
    // hint. Alternative dates and plan suggestions belong to the full
    // composer, where there is room to choose between them.
    final primaryDate = nlp.date;
    return [
      for (final suggestion in active)
        if (suggestion.action == R9SuggestionAction.due &&
                suggestion.result.date == primaryDate ||
            suggestion.action == R9SuggestionAction.repeat)
          suggestion,
    ];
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

  Widget _nlpHint(
    BuildContext context,
    R9ComposerDraft draft,
    List<R9Suggestion> suggestions,
  ) {
    final ds = context.r9;
    final primary = suggestions.first;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        0,
        widget.mobile ? 16 : 12,
        4,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
        decoration: BoxDecoration(
          color: ds.warnSoft,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        ),
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.auto_awesome_outlined, size: 12, color: ds.warn),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                r9s.captureNlpDetected(_suggestionTarget(primary)),
                style: R9Type.micro.copyWith(color: ds.warn),
              ),
            ),
            for (final suggestion in suggestions)
              _nlpButton(
                context,
                suggestion.action == R9SuggestionAction.repeat
                    ? r9s.captureSetRepeat
                    : r9s.captureSetDue,
                onTap: () => _notifier.applySuggestion(suggestion),
              ),
            _nlpButton(
              context,
              r9s.nlpIgnore,
              onTap: _notifier.dismissSuggestions,
            ),
          ],
        ),
      ),
    );
  }

  Widget _nlpButton(
    BuildContext context,
    String label, {
    required VoidCallback onTap,
  }) {
    final ds = context.r9;
    return TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: ds.ink2,
        textStyle: R9Type.micro,
      ),
      onPressed: onTap,
      child: Text(label, style: R9Type.micro.copyWith(color: ds.ink2)),
    );
  }

  Widget _errorRow(BuildContext context, String message) {
    final ds = context.r9;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        widget.mobile ? 16 : 12,
        0,
        widget.mobile ? 16 : 12,
        4,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 2, 2, 2),
        decoration: BoxDecoration(
          color: ds.dangerSoft,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                message,
                style: R9Type.micro.copyWith(color: ds.danger),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: _noCalendarError ? ds.primary : ds.danger,
              ),
              onPressed: _noCalendarError
                  ? _openCalendarSettings
                  : (_submitting ? null : _submit),
              child: Text(
                _noCalendarError
                    ? (Localizations.localeOf(context).languageCode == 'zh'
                          ? '管理日历'
                          : 'Manage calendars')
                    : r9s.retry,
                style: R9Type.meta.copyWith(
                  color: _noCalendarError ? ds.primary : ds.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _foot(BuildContext context) {
    final ds = context.r9;
    return Container(
      padding: widget.compact
          ? const EdgeInsets.fromLTRB(4, 2, 12, 6)
          : EdgeInsets.fromLTRB(
              widget.mobile ? 8 : 4,
              4,
              widget.mobile ? 16 : 12,
              widget.mobile ? 10 + MediaQuery.paddingOf(context).bottom : 10,
            ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Row(
        children: [
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              foregroundColor: ds.ink2,
            ),
            onPressed: _upgrade,
            child: Text(
              r9s.moreOptions,
              style: R9Type.meta.copyWith(
                color: ds.ink2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const Spacer(),
          R9Button(
            label: _submitting ? r9s.adding : r9s.save,
            variant: R9ButtonVariant.primary,
            height: 48,
            onPressed: _submitting ? null : _submit,
          ),
        ],
      ),
    );
  }

  void _cancel() => cancelR9Capture(ref);

  void _openCalendarSettings() {
    final workspace = ref.read(r9WorkspaceProvider.notifier);
    cancelR9Capture(ref);
    workspace.openOverlay(
      R9Overlay.settings,
      settingsSection: R9SettingsSection.calendar.name,
    );
  }

  /// Upgrades L0 to L1 on the same Draft without touching the title or the
  /// NLP suggestions (R12 §6.8 clause 8).
  void _upgrade() {
    _notifier.update(
      (d) => d.copyWith(
        capture: false,
        captureResumed: false,
        captureDate: null,
        more: false,
      ),
    );
  }

  /// Returns to the existing live draft at the tier it was opened in.
  void _continueDraft() {
    _notifier.update(
      (d) =>
          d.copyWith(capture: false, captureResumed: false, captureDate: null),
    );
  }

  Future<void> _submit() async {
    if (_submitting) return;
    final draft = ref.read(r9ComposerProvider);
    if (draft == null) return;
    final title = draft.title.trim();
    if (title.isEmpty) {
      _toast(context, r9s.composerTitleRequired);
      _titleFocus.requestFocus();
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
      _noCalendarError = false;
    });
    final updateWidget = ref.read(updateHomeWidgetProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final workspace = ref.read(r9WorkspaceProvider.notifier);
    final deleteTodo = ref.read(deleteTodoProvider);
    final deleteEvent = ref.read(deleteEventProvider);
    final undoLabel = R9EditorStrings.of(context).undo;
    final zh = Localizations.localeOf(context).languageCode == 'zh';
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
          // A successful L0 closes immediately and refreshes widgets; it never
          // jumps into the full Composer.
          ref.read(r9ComposerProvider.notifier).close();
          ref.read(r9ComposerOpenProvider.notifier).state = false;
          unawaited(updateWidget());
          final message = created.planDropped
              ? '${r9s.added(created.title)} · ${r9s.planOutsideRule}'
              : r9s.added(created.title);
          messenger?.hideCurrentSnackBar();
          messenger?.showR9SnackBar(
            SnackBar(
              content: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Expanded(child: Text(message)),
                  TextButton(
                    onPressed: () => created.isTodo
                        ? deleteTodo(created.id)
                        : deleteEvent(created.id),
                    child: Text(undoLabel),
                  ),
                  TextButton(
                    onPressed: () => created.isTodo
                        ? workspace.openTodo(created.id)
                        : workspace.openEvent(created.id),
                    child: Text(r9s.viewAction),
                  ),
                ],
              ),
              showCloseIcon: true,
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 6),
            ),
          );
        case R9ComposerSubmitFailure.titleRequired:
          _toast(context, r9s.composerTitleRequired);
          _titleFocus.requestFocus();
        case R9ComposerSubmitFailure.noCalendar:
          setState(() {
            _noCalendarError = true;
            _error = r9s.noCalendarYet;
          });
        case R9ComposerSubmitFailure.eventEndAfterStart:
          setState(() => _error = r9s.eventEndAfterStart);
        case R9ComposerSubmitFailure.reminderInPast:
          setState(() => _error = r9s.reminderInPast);
        case R9ComposerSubmitFailure.invalidRecurrence:
          setState(
            () => _error = zh
                ? '重复规则无效，请调整后再保存'
                : 'The repeat rule is invalid. Adjust it before saving.',
          );
        case R9ComposerSubmitFailure.cancelled:
          break;
        case R9ComposerSubmitFailure.writeFailed:
          // Failure keeps the draft/input intact and offers an inline retry.
          final err = result.error;
          final msg = _captureDomainError(zh, err) ?? r9s.saveFailedRetry;
          setState(() => _error = msg);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  String? _captureDomainError(bool zh, Object? error) {
    if (error is ArgumentError) {
      final msg = '${error.message ?? error}';
      if (msg.contains('startDate cannot be after dueDate')) {
        return zh
            ? '开始日期不能晚于截止日期。'
            : 'Start cannot be after the due date.';
      }
      if (msg.contains("subtask must stay in its parent's space")) {
        return zh
            ? '子任务必须与父任务保持在同一空间。'
            : 'A subtask must stay in its parent\'s space.';
      }
    } else if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Recurring Todo creation requires')) {
        return zh
            ? '重复规则不完整，请在完整编辑器中设置。'
            : 'The repeat rule is incomplete. Configure it in the full editor.';
      }
    }
    return null;
  }

  void _toast(BuildContext context, String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showR9SnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }
}
