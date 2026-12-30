import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/providers/ai_provider.dart';
import '../../../domain/providers/feature_flags_provider.dart';
import '../../../l10n/r9_ai_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../feedback.dart';
import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import 'ai_proposal.dart';
import 'ai_review.dart';
import 'ai_widgets.dart';

enum _AiMode { proposal, chat }

enum _OnlineState {
  loading,
  error,
  unconfigured,
  configuredDisabled,
  ready,
}

/// Per-container session memory so drafts and an explicit mode choice survive
/// the `R9Overlay.ai → R9Overlay.settings → R9Overlay.ai` remount without
/// leaking across tests or auto-sending anything.
class _AiSession {
  String proposalDraft = '';
  String chatDraft = '';
  bool returningFromSettings = false;
  _AiMode? savedMode;
}

final _r9AiSessionProvider = Provider<_AiSession>((ref) => _AiSession());

/// R9.1 AI assistant.
///
/// Two surfaces share one page with explicit data and write boundaries:
/// - 提案: the local, deterministic proposer over the real store — offline,
///   never sends content to an external model, and always passes through a
///   review card before writing.
/// - 对话: the online remote chat using the OpenAI-compatible endpoint and
///   model configured in Settings · AI. It never edits records.
///
/// When online AI is enabled and configured, opening the default entry lands
/// directly in ready-to-type online chat while respecting explicit mode
/// switches, unsent drafts, and round-trips through Settings.
class R9AiPage extends ConsumerStatefulWidget {
  const R9AiPage({super.key, this.startInChat = false});

  /// `/ai-chat` opens the remote conversation directly, as the old route did.
  final bool startInChat;

  @override
  ConsumerState<R9AiPage> createState() => _R9AiPageState();
}

class _R9AiPageState extends ConsumerState<R9AiPage> {
  final _input = TextEditingController();
  final _chatInput = TextEditingController();
  final _proposalFocus = FocusNode();
  final _chatFocus = FocusNode();
  final _proposalScroll = ScrollController();
  final _chatScroll = ScrollController();
  final _chatEmptyScroll = ScrollController();

  _AiMode? _userMode;
  bool _busy = false;
  bool _chatBusy = false;
  bool _seedingDrafts = false;

  _AiSession get _session => ref.read(_r9AiSessionProvider);

  @override
  void initState() {
    super.initState();
    final session = _session;
    _seedingDrafts = true;
    _input.text = session.proposalDraft;
    _chatInput.text = session.chatDraft;
    _seedingDrafts = false;

    if (widget.startInChat) {
      _userMode = _AiMode.chat;
    } else if (session.returningFromSettings) {
      _userMode = session.savedMode;
      session.returningFromSettings = false;
      session.savedMode = null;
    }

    _input.addListener(_onProposalDraftChanged);
    _chatInput.addListener(_onChatDraftChanged);
  }

  @override
  void dispose() {
    _input.removeListener(_onProposalDraftChanged);
    _chatInput.removeListener(_onChatDraftChanged);
    _input.dispose();
    _chatInput.dispose();
    _proposalFocus.dispose();
    _chatFocus.dispose();
    _proposalScroll.dispose();
    _chatScroll.dispose();
    _chatEmptyScroll.dispose();
    super.dispose();
  }

  void _onProposalDraftChanged() {
    if (_seedingDrafts) return;
    _session.proposalDraft = _input.text;
    // If the user starts typing a proposal draft before async status settles,
    // keep them on Proposals so the cursor and draft are never yanked away.
    if (_userMode == null && _input.text.isNotEmpty) {
      _userMode = _AiMode.proposal;
    }
  }

  void _onChatDraftChanged() {
    if (_seedingDrafts) return;
    _session.chatDraft = _chatInput.text;
    if (_userMode == null && _chatInput.text.isNotEmpty) {
      _userMode = _AiMode.chat;
    }
  }

  _OnlineState _resolveOnlineState(
    AsyncValue<FeatureFlags> flagsAsync,
    AsyncValue<AiConfig?> configAsync,
  ) {
    if (flagsAsync.hasError || configAsync.hasError) return _OnlineState.error;
    if (!flagsAsync.hasValue || !configAsync.hasValue) {
      return _OnlineState.loading;
    }
    final aiEnabled = flagsAsync.requireValue.isEnabled(FeatureFlag.aiAssistant);
    final config = configAsync.requireValue;
    if (config == null) return _OnlineState.unconfigured;
    return aiEnabled ? _OnlineState.ready : _OnlineState.configuredDisabled;
  }

  _AiMode? _effectiveMode(_OnlineState onlineState) {
    if (_userMode != null) return _userMode;
    return switch (onlineState) {
      _OnlineState.ready => _AiMode.chat,
      _OnlineState.loading => null,
      _OnlineState.error ||
      _OnlineState.unconfigured ||
      _OnlineState.configuredDisabled => _AiMode.proposal,
    };
  }

  void _selectMode(_AiMode mode) {
    setState(() => _userMode = mode);
  }

  void _retryOnlineLoad() {
    ref.invalidate(featureFlagsProvider);
    ref.invalidate(aiConfigProvider);
  }

  void _fillDraft(
    TextEditingController controller,
    FocusNode focusNode,
    String text,
  ) {
    void apply() {
      controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      focusNode.requestFocus();
    }

    if (controller.text.trim().isEmpty) {
      apply();
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) {
      return;
    }
    messenger.hideCurrentSnackBar();
    messenger.showR9SnackBar(
      SnackBar(
        content: Text(r9s.aiDraftKeptNotice),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: r9s.aiDraftReplaceAction,
          onPressed: () {
            if (!mounted) return;
            apply();
          },
        ),
      ),
    );
  }

  Future<void> _generate() async {
    final sentence = _input.text.trim();
    if (sentence.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final items = await ref.read(r9ProposalEngineProvider).propose(sentence);
      if (!mounted) return;
      setState(() => _busy = false);
      if (items.isEmpty) return;
      final result = await showR9ProposalReview(
        context,
        ref,
        sentence: sentence,
        items: items,
      );
      if (!mounted || result == null) return;
      _toastResult(result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toastResult(R9ProposalApplyResult result) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final skipped = result.record.items
        .where((i) => i.status == R9ProposalStatus.skipped)
        .length;
    messenger.hideCurrentSnackBar();
    if (result.applied == 0) {
      final first = result.record.items
          .firstWhere(
            (i) => i.status == R9ProposalStatus.failed,
            orElse: () => result.record.items.first,
          )
          .text;
      messenger.showR9SnackBar(
        SnackBar(
          content: Text(
            result.failed > 0 ? r9s.aiSomeFailed(first) : r9s.aiNothingApplied,
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    // Partial success must keep both facts in one message. Showing the failure
    // detail as a second SnackBar replaced the first one — and with it the
    // only Undo entry the user had.
    final failedNote = result.failed == 0
        ? ''
        : ' · ${r9s.aiSomeFailed(result.record.items.firstWhere((i) => i.status == R9ProposalStatus.failed, orElse: () => result.record.items.first).text)}';
    messenger.showR9SnackBar(
      SnackBar(
        content: Text('${r9s.aiApplied(result.applied, skipped)}$failedNote'),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 7),
        action: SnackBarAction(
          label: r9s.aiUndoThis,
          onPressed: () => _undo(result.record),
        ),
      ),
    );
  }

  Future<void> _undo(R9ProposalRecord record) async {
    final outcome = await undoProposal(ref, record);
    if (!mounted) return;
    final message = switch (outcome) {
      R9UndoOutcome.done => r9s.aiUndone,
      R9UndoOutcome.touched => r9s.aiUndoTouched,
      R9UndoOutcome.recordGone => r9s.aiUndoGone,
      R9UndoOutcome.identityChanged => r9s.aiUndoIdentityChanged,
    };
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showR9SnackBar(
        SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
      );
  }

  Future<void> _sendChat(_OnlineState onlineState) async {
    final text = _chatInput.text.trim();
    if (text.isEmpty || _chatBusy || onlineState != _OnlineState.ready) return;
    _chatInput.clear();
    setState(() => _chatBusy = true);
    try {
      await ref.read(aiChatProvider.notifier).sendMessage(text);
    } finally {
      if (mounted) setState(() => _chatBusy = false);
    }
  }

  Future<void> _retryChat() async {
    if (_chatBusy) return;
    setState(() => _chatBusy = true);
    try {
      await ref.read(aiChatProvider.notifier).retry();
    } finally {
      if (mounted) setState(() => _chatBusy = false);
    }
  }

  Future<void> _clearChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: R9Motion.dialogStyle(context),
      builder: (ctx) => AlertDialog(
        title: Text(r9s.aiChatClear),
        content: Text(r9s.aiChatClearConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(r9s.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(r9s.aiChatClear),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    ref.read(aiChatProvider.notifier).clear();
  }

  void _openAiSettings(_AiMode? currentMode) {
    final session = _session;
    session.proposalDraft = _input.text;
    session.chatDraft = _chatInput.text;
    session.returningFromSettings = true;
    // Preserve explicit choice and active drafts across the Settings round-trip.
    // Leaving `savedMode` null when opening from an untouched Proposals screen
    // lets returning after setup land directly in ready online chat.
    if (currentMode == _AiMode.chat) {
      session.savedMode = _AiMode.chat;
    } else if (_userMode != null) {
      session.savedMode = _userMode;
    } else if (_input.text.trim().isNotEmpty) {
      session.savedMode = _AiMode.proposal;
    } else {
      session.savedMode = null;
    }
    ref
        .read(r9WorkspaceProvider.notifier)
        .openOverlay(R9Overlay.settings, settingsSection: 'ai');
  }

  @override
  Widget build(BuildContext context) {
    final flagsAsync = ref.watch(featureFlagsProvider);
    final configAsync = ref.watch(aiConfigProvider);
    final onlineState = _resolveOnlineState(flagsAsync, configAsync);
    final aiEnabled =
        flagsAsync.valueOrNull?.isEnabled(FeatureFlag.aiAssistant) ?? false;
    final config = configAsync.valueOrNull;
    final mode = _effectiveMode(onlineState);
    final segmentedValue = mode ?? _AiMode.proposal;

    return Column(
      children: [
        _header(
          context,
          onlineState: onlineState,
          mode: mode,
        ),
        _modeBar(
          context,
          onlineState: onlineState,
          aiEnabled: aiEnabled,
          mode: segmentedValue,
        ),
        Expanded(
          child: switch (mode) {
            null => _loadingBody(context),
            _AiMode.proposal => _proposalBody(
              context,
              onlineState: onlineState,
              aiEnabled: aiEnabled,
              config: config,
            ),
            _AiMode.chat => _chatBody(
              context,
              onlineState: onlineState,
              aiEnabled: aiEnabled,
              config: config,
            ),
          },
        ),
      ],
    );
  }

  Widget _header(
    BuildContext context, {
    required _OnlineState onlineState,
    required _AiMode? mode,
  }) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final title = Text(
      r9s.aiLocalTitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: desktop ? TextAlign.start : TextAlign.center,
      style: desktop
          // me.js aiView `.aux-top span`: 12.5px muted beside the back arrow.
          ? R9Type.meta.copyWith(fontSize: 12.5, color: ds.muted)
          // `.m-sub-top b`: 15px 600, centred.
          : R9Type.rowTitle.copyWith(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: ds.ink,
            ),
    );
    final clear = mode == _AiMode.chat && ref.watch(aiChatProvider).isNotEmpty
        ? R9IconButton(
            icon: Icons.delete_outline,
            iconSize: 17,
            tooltip: r9s.aiChatClear,
            onPressed: _chatBusy ? null : _clearChat,
          )
        : null;
    // One configure entry per mode, never two at once. Proposals own the
    // bottom "配置" button; a disabled or unconfigured chat owns the state
    // card's settings button. Only a ready chat — whose empty state carries
    // no action — keeps this header icon.
    final chatReady = mode == _AiMode.chat && onlineState == _OnlineState.ready;
    final configure = chatReady
        ? R9IconButton(
            icon: Icons.tune,
            iconSize: 17,
            tooltip: r9s.aiConfig,
            onPressed: () => _openAiSettings(mode),
          )
        : null;
    return Container(
      // me.js aiView: desktop `.aux-top` is 50px with the title beside the back
      // arrow; phone `.m-sub-top` is 52px and centres it.
      height: desktop ? 50 : 52,
      padding: EdgeInsets.symmetric(horizontal: desktop ? 18 : 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      child: Row(
        children: [
          R9IconButton(
            icon: Icons.arrow_back,
            iconSize: 18,
            tooltip: r9s.back,
            onPressed: () =>
                ref.read(r9WorkspaceProvider.notifier).closeOverlay(),
          ),
          if (desktop) ...[
            const SizedBox(width: 10),
            Expanded(child: title),
            if (clear != null) clear,
            if (configure != null) configure,
          ] else ...[
            Expanded(child: Center(child: title)),
            if (clear != null) clear,
            if (configure != null) configure,
            const SizedBox(width: 4),
          ],
        ],
      ),
    );
  }

  Widget _modeBar(
    BuildContext context, {
    required _OnlineState onlineState,
    required bool aiEnabled,
    required _AiMode mode,
  }) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final (statusColor, statusText) = switch (onlineState) {
      _OnlineState.loading => (ds.faint, r9s.aiStatusLoadingLine),
      _OnlineState.error => (ds.danger, r9s.aiStatusErrorLine),
      _OnlineState.unconfigured => (
        ds.warn,
        r9s.aiStatusLine(enabled: aiEnabled, configured: false),
      ),
      _OnlineState.configuredDisabled => (
        ds.faint,
        r9s.aiStatusLine(enabled: false, configured: true),
      ),
      _OnlineState.ready => (
        ds.primary,
        r9s.aiStatusLine(enabled: true, configured: true),
      ),
    };
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            statusText,
            style: R9Type.meta.copyWith(fontSize: 11.5, color: ds.muted),
          ),
        ),
      ],
    );
    final segmented = R9Segmented<_AiMode>(
      value: mode,
      options: [
        R9SegmentedOption(_AiMode.proposal, r9s.aiModeProposal),
        R9SegmentedOption(_AiMode.chat, r9s.aiModeChat),
      ],
      onChanged: _selectMode,
    );
    final shortViewport = MediaQuery.sizeOf(context).height < 700;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        desktop ? 30 : 20,
        shortViewport ? 10 : 14,
        desktop ? 30 : 20,
        0,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 920),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final largeText = MediaQuery.textScalerOf(context).scale(14) > 16;
              final stack = constraints.maxWidth < 500 || largeText;
              if (stack) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    segmented,
                    const SizedBox(height: 8),
                    status,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  segmented,
                  const SizedBox(width: 12),
                  Expanded(child: status),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _loadingBody(BuildContext context) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        desktop ? 30 : 20,
        18,
        desktop ? 30 : 20,
        28,
      ),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: R9AiStatePanel(
              title: r9s.aiLoadingTitle,
              body: r9s.aiLoadingBody,
              iconColor: ds.primary,
              loading: true,
              footer: const R9AiCapabilityCompare(onlineActive: false),
            ),
          ),
        ),
      ],
    );
  }

  Widget _proposalBody(
    BuildContext context, {
    required _OnlineState onlineState,
    required bool aiEnabled,
    required AiConfig? config,
  }) {
    final ds = context.r9;
    final records = ref.watch(r9AiProposalsProvider);
    final desktop = context.r9Desktop;
    final shortViewport = MediaQuery.sizeOf(context).height < 700;
    final hasOnlineSettingsAction =
        onlineState == _OnlineState.unconfigured ||
        (onlineState == _OnlineState.configuredDisabled && config != null);
    return Scrollbar(
      controller: _proposalScroll,
      child: ListView(
        controller: _proposalScroll,
        padding: EdgeInsets.fromLTRB(
          desktop ? 30 : 20,
          shortViewport ? 12 : 18,
          desktop ? 30 : 20,
          28,
        ),
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Phone keeps the single "AI 助手" title in the header band;
                  // only the desktop auxiliary top bar needs the content heading.
                  if (desktop) ...[
                    Text(
                      r9s.aiLocalTitle,
                      style: R9Type.sectionTitle.copyWith(
                        fontSize: 22,
                        color: ds.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Text(
                    r9s.aiLocalIntro,
                    style: R9Type.body.copyWith(color: ds.muted),
                  ),
                  SizedBox(height: shortViewport ? 10 : 12),
                  R9AiContextStrip(
                    icon: Icons.offline_pin_outlined,
                    badgeLabel: r9s.aiBoundaryLocalBadge,
                    note: r9s.aiBoundaryLocalNote,
                    accentColor: ds.ok,
                    compact: shortViewport,
                    trailing: onlineState == _OnlineState.ready && config != null
                        ? R9Button(
                            label: r9s.aiProposalSwitchToChatAction,
                            icon: Icons.chat_bubble_outline,
                            small: true,
                            onPressed: () => _selectMode(_AiMode.chat),
                          )
                        : onlineState == _OnlineState.error
                        ? R9Button(
                            label: r9s.aiChatRetry,
                            icon: Icons.refresh,
                            small: true,
                            onPressed: _retryOnlineLoad,
                          )
                        : null,
                  ),
                  if (onlineState == _OnlineState.unconfigured) ...[
                    const SizedBox(height: 8),
                    R9AiContextStrip(
                      key: const ValueKey('r9-ai-online-status-strip'),
                      icon: Icons.cloud_outlined,
                      badgeLabel: r9s.aiStatusOnlineNeedConfig,
                      note: r9s.aiProposalOnlineUnconfiguredNote(
                        switchEnabled: aiEnabled,
                      ),
                      accentColor: ds.warn,
                      backgroundColor: ds.warnSoft,
                      borderColor: ds.warn.withValues(alpha: 0.3),
                      compact: shortViewport,
                      trailing: Tooltip(
                        message: r9s.aiConfig,
                        child: R9Button(
                          label: r9s.aiGoConfigure,
                          icon: Icons.arrow_forward,
                          small: true,
                          onPressed: () => _openAiSettings(_AiMode.proposal),
                        ),
                      ),
                    ),
                  ] else if (onlineState == _OnlineState.configuredDisabled &&
                      config != null) ...[
                    const SizedBox(height: 8),
                    R9AiContextStrip(
                      key: const ValueKey('r9-ai-online-status-strip'),
                      icon: Icons.cloud_off_outlined,
                      badgeLabel: r9s.aiStatusOnlineOff,
                      badgeTrailing: R9AiPill(
                        key: const ValueKey('r9-ai-saved-model-pill'),
                        icon: Icons.memory_outlined,
                        label: r9s.aiSavedModelBadge(
                          _modelWithHost(config),
                        ),
                        foreground: ds.ink2,
                        background: ds.surface2,
                        borderColor: ds.line,
                        maxWidth: desktop
                            ? 320
                            : (MediaQuery.sizeOf(context).width >= 560
                                  ? 280
                                  : null),
                      ),
                      note: r9s.aiProposalOnlineDisabledNote(config.model),
                      accentColor: ds.muted,
                      backgroundColor: ds.surface,
                      borderColor: ds.line,
                      compact: shortViewport,
                      trailing: Tooltip(
                        message: r9s.aiConfig,
                        child: R9Button(
                          label: r9s.aiGoEnable,
                          icon: Icons.power_settings_new,
                          small: true,
                          onPressed: () => _openAiSettings(_AiMode.proposal),
                        ),
                      ),
                    ),
                  ] else if (onlineState == _OnlineState.ready &&
                      config != null) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: R9AiPill(
                        icon: Icons.memory_outlined,
                        label: r9s.aiProposalSwitchToChat(config.model),
                        foreground: ds.primary,
                        background: ds.primarySoft,
                        borderColor: ds.primary.withValues(alpha: 0.25),
                      ),
                    ),
                  ],
                  SizedBox(height: shortViewport ? 12 : 16),
                  _composeBox(
                    context,
                    showConfigureButton: !hasOnlineSettingsAction,
                  ),
                  const SizedBox(height: 10),
                  // me.js `aiInner`: 提案记录 is a `.section-h` — an 11px
                  // letterspaced label with the count beside it, not a 13px row title.
                  R9SectionHead(
                    label: r9s.aiHistory,
                    action: Text(
                      '${records.length}',
                      style: R9Type.meta.copyWith(color: ds.muted),
                    ),
                  ),
                  Text(
                    r9s.aiHistoryNote,
                    style: R9Type.micro.copyWith(
                      fontSize: 11,
                      height: 1.5,
                      color: ds.faint,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (records.isEmpty)
                    R9EmptyState(
                      title: r9s.aiNoProposals,
                      body: r9s.aiNoProposalsBody,
                      compact: true,
                    )
                  else
                    for (final record in records.reversed)
                      R9AiHistoryCard(
                        record: record,
                        onUndo: () => _undo(record),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _modelWithHost(AiConfig config) {
    final host = r9AiEndpointHost(config.baseUrl);
    return host == null ? config.model : '${config.model} · $host';
  }

  Widget _composeBox(
    BuildContext context, {
    required bool showConfigureButton,
  }) {
    final ds = context.r9;
    final examples = r9s.aiProposalExamples;
    return R9Surface(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            r9s.aiOneLine,
            style: R9Type.fieldLabel.copyWith(color: ds.muted),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _input,
            focusNode: _proposalFocus,
            minLines: 1,
            maxLines: 3,
            onSubmitted: (_) => _generate(),
            style: R9Type.body.copyWith(fontSize: 14, color: ds.ink),
            decoration: InputDecoration(
              hintText: r9s.aiOneLineHint,
              hintStyle: R9Type.body.copyWith(color: ds.faint),
              filled: true,
              fillColor: ds.surface2,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 11,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                borderSide: BorderSide(color: ds.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                borderSide: BorderSide(color: ds.primary),
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Keep the two actions side by side on normal widths; stack cleanly
          // only on extremely narrow viewports so labels never crush.
          LayoutBuilder(
            builder: (context, constraints) {
              final generateBtn = R9Button(
                label: _busy ? '…' : r9s.aiGenerate,
                icon: Icons.auto_awesome,
                variant: R9ButtonVariant.primary,
                large: true,
                stretch: true,
                onPressed: _busy ? null : _generate,
              );
              // Keeps the single proposal-mode configure entry discoverable
              // by the same "Configure" tooltip the page used historically.
              final configBtn = Tooltip(
                message: r9s.aiConfig,
                child: R9Button(
                  label: r9s.aiConfig,
                  large: true,
                  stretch: true,
                  onPressed: () => _openAiSettings(_AiMode.proposal),
                ),
              );
              if (!showConfigureButton) {
                return generateBtn;
              }
              if (constraints.maxWidth < 260) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    generateBtn,
                    const SizedBox(height: 8),
                    configBtn,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: generateBtn),
                  const SizedBox(width: 8),
                  Expanded(child: configBtn),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Text(
            r9s.aiProposalExampleHint,
            style: R9Type.micro.copyWith(fontSize: 11, color: ds.faint),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final example in examples)
                R9AiExampleChip(
                  label: example,
                  onTap: () => _fillDraft(_input, _proposalFocus, example),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chatBody(
    BuildContext context, {
    required _OnlineState onlineState,
    required bool aiEnabled,
    required AiConfig? config,
  }) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    final shortViewport = MediaQuery.sizeOf(context).height < 700;

    if (onlineState == _OnlineState.loading) {
      return _loadingBody(context);
    }

    if (onlineState == _OnlineState.error) {
      return ListView(
        padding: EdgeInsets.fromLTRB(
          desktop ? 30 : 20,
          shortViewport ? 14 : 22,
          desktop ? 30 : 20,
          28,
        ),
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: R9AiStatePanel(
                title: r9s.aiLoadErrorTitle,
                body: r9s.aiLoadErrorBody,
                icon: Icons.error_outline,
                iconColor: ds.danger,
                action: R9Button(
                  label: r9s.aiChatRetry,
                  icon: Icons.refresh,
                  variant: R9ButtonVariant.primary,
                  onPressed: _retryOnlineLoad,
                ),
                footer: const R9AiCapabilityCompare(onlineActive: false),
              ),
            ),
          ),
        ],
      );
    }

    if (onlineState != _OnlineState.ready || config == null) {
      final unconfigured = onlineState == _OnlineState.unconfigured;
      final savedModelNote =
          onlineState == _OnlineState.configuredDisabled && config != null
          ? r9s.aiChatSavedModelHint(
              config.model,
              host: r9AiEndpointHost(config.baseUrl),
            )
          : null;
      return ListView(
        padding: EdgeInsets.fromLTRB(
          desktop ? 30 : 20,
          shortViewport ? 14 : 22,
          desktop ? 30 : 20,
          28,
        ),
        children: [
          Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: R9AiStatePanel(
                title: unconfigured
                    ? r9s.aiChatNeedConfigTitle
                    : r9s.aiChatNeedEnableTitle,
                body: unconfigured
                    ? (aiEnabled
                          ? r9s.aiChatNeedConfig
                          : r9s.aiChatNeedConfigSwitchOff)
                    : r9s.aiChatNeedEnable,
                icon: unconfigured
                    ? Icons.cloud_outlined
                    : Icons.cloud_off_outlined,
                iconColor: unconfigured ? ds.warn : ds.muted,
                note: savedModelNote,
                action: R9Button(
                  label: unconfigured ? r9s.aiGoConfigure : r9s.aiGoEnable,
                  variant: R9ButtonVariant.primary,
                  onPressed: () => _openAiSettings(_AiMode.chat),
                ),
                footer: const R9AiCapabilityCompare(onlineActive: false),
              ),
            ),
          ),
        ],
      );
    }

    final modelBadge = _modelWithHost(config);
    final messages = ref.watch(aiChatProvider);
    final hasTrailingError = messages.isNotEmpty && messages.last.isError;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            desktop ? 30 : 20,
            shortViewport ? 8 : 12,
            desktop ? 30 : 20,
            0,
          ),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: R9AiContextStrip(
                icon: Icons.public,
                badgeLabel: r9s.aiBoundaryChatBadge,
                note: r9s.aiBoundaryChatNote,
                accentColor: ds.primary,
                compact: shortViewport,
                trailing: R9AiPill(
                  key: const ValueKey('r9-ai-model-pill'),
                  icon: Icons.memory_outlined,
                  label: modelBadge,
                  foreground: ds.primary,
                  background: ds.surface,
                  borderColor: ds.primary.withValues(alpha: 0.3),
                  maxWidth: desktop
                      ? 320
                      : (MediaQuery.sizeOf(context).width >= 560 ? 280 : null),
                ),
              ),
            ),
          ),
        ),
        Expanded(
          child: messages.isEmpty
              ? Scrollbar(
                  controller: _chatEmptyScroll,
                  child: ListView(
                    controller: _chatEmptyScroll,
                    padding: EdgeInsets.fromLTRB(
                      desktop ? 30 : 20,
                      shortViewport ? 12 : 20,
                      desktop ? 30 : 20,
                      16,
                    ),
                    children: [
                      Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 920),
                          child: _chatEmptyContent(
                            context,
                            config: config,
                            compact: shortViewport,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : Scrollbar(
                  controller: _chatScroll,
                  child: ListView.builder(
                    controller: _chatScroll,
                    reverse: true,
                    padding: EdgeInsets.fromLTRB(
                      desktop ? 30 : 20,
                      14,
                      desktop ? 30 : 20,
                      14,
                    ),
                    itemCount: messages.length + (_chatBusy ? 1 : 0),
                    itemBuilder: (context, index) {
                      final isThinking = _chatBusy && index == 0;
                      final bubble = isThinking
                          ? R9AiChatBubble(
                              role: 'assistant',
                              roleLabel: config.model,
                              text: r9s.aiChatThinking,
                              thinking: true,
                            )
                          : () {
                              final msgIndex =
                                  messages.length -
                                  1 -
                                  (index - (_chatBusy ? 1 : 0));
                              final message = messages[msgIndex];
                              final isLatestError =
                                  message.isError &&
                                  msgIndex == messages.length - 1 &&
                                  hasTrailingError;
                              return R9AiChatBubble(
                                role: message.role,
                                roleLabel: message.role == 'user'
                                    ? r9s.aiChatRoleUser
                                    : config.model,
                                text: message.isError
                                    ? r9s.aiChatFailed
                                    : message.content,
                                error: message.isError,
                                onRetry: isLatestError && !_chatBusy
                                    ? _retryChat
                                    : null,
                              );
                            }();
                      return Align(
                        alignment: Alignment.topCenter,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 920),
                          child: bubble,
                        ),
                      );
                    },
                  ),
                ),
        ),
        _chatComposer(
          context,
          onlineState: onlineState,
          compact: shortViewport,
        ),
      ],
    );
  }

  Widget _chatEmptyContent(
    BuildContext context, {
    required AiConfig config,
    required bool compact,
  }) {
    final ds = context.r9;
    final prompts = r9s.aiChatPromptItems;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9Surface(
          padding: EdgeInsets.fromLTRB(
            compact ? 14 : 18,
            compact ? 14 : 18,
            compact ? 14 : 18,
            compact ? 14 : 18,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: compact ? 30 : 36,
                    height: compact ? 30 : 36,
                    decoration: BoxDecoration(
                      color: ds.primarySoft,
                      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.auto_awesome_outlined,
                      size: compact ? 16 : 18,
                      color: ds.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r9s.aiChatEmpty,
                          style: R9Type.sectionTitle.copyWith(
                            fontSize: compact ? 15.5 : 17,
                            color: ds.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${r9s.aiChatActiveModel}: ${config.model}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: R9Type.meta.copyWith(
                            fontSize: 12,
                            color: ds.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SizedBox(height: compact ? 8 : 10),
              Text(
                r9s.aiChatEmptyBody,
                style: R9Type.body.copyWith(
                  fontSize: 13.5,
                  height: 1.55,
                  color: ds.muted,
                ),
              ),
              SizedBox(height: compact ? 10 : 14),
              Text(
                r9s.aiChatExampleHint,
                style: R9Type.micro.copyWith(fontSize: 11.5, color: ds.faint),
              ),
              const SizedBox(height: 8),
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth >= 600) {
                    return Column(
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: R9AiPromptCard(
                                label: prompts[0].label,
                                prompt: prompts[0].prompt,
                                compact: compact,
                                onTap: () => _fillDraft(
                                  _chatInput,
                                  _chatFocus,
                                  prompts[0].prompt,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: R9AiPromptCard(
                                label: prompts[1].label,
                                prompt: prompts[1].prompt,
                                compact: compact,
                                onTap: () => _fillDraft(
                                  _chatInput,
                                  _chatFocus,
                                  prompts[1].prompt,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: R9AiPromptCard(
                                label: prompts[2].label,
                                prompt: prompts[2].prompt,
                                compact: compact,
                                onTap: () => _fillDraft(
                                  _chatInput,
                                  _chatFocus,
                                  prompts[2].prompt,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: R9AiPromptCard(
                                label: prompts[3].label,
                                prompt: prompts[3].prompt,
                                compact: compact,
                                onTap: () => _fillDraft(
                                  _chatInput,
                                  _chatFocus,
                                  prompts[3].prompt,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < prompts.length; i++) ...[
                        if (i > 0) const SizedBox(height: 8),
                        R9AiPromptCard(
                          label: prompts[i].label,
                          prompt: prompts[i].prompt,
                          compact: compact,
                          onTap: () => _fillDraft(
                            _chatInput,
                            _chatFocus,
                            prompts[i].prompt,
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        if (!compact) ...[
          const SizedBox(height: 12),
          const R9AiCapabilityCompare(onlineActive: true),
        ],
      ],
    );
  }

  Widget _chatComposer(
    BuildContext context, {
    required _OnlineState onlineState,
    required bool compact,
  }) {
    final ds = context.r9;
    final desktop = context.r9Desktop;
    return Container(
      decoration: BoxDecoration(
        color: ds.bg,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            desktop ? 30 : 16,
            compact ? 8 : 10,
            desktop ? 30 : 16,
            compact ? 10 : 12,
          ),
          child: Align(
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('r9-ai-chat-input'),
                          controller: _chatInput,
                          focusNode: _chatFocus,
                          minLines: 1,
                          maxLines: 4,
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _sendChat(onlineState),
                          style: R9Type.body.copyWith(
                            fontSize: 14,
                            color: ds.ink,
                          ),
                          decoration: InputDecoration(
                            hintText: r9s.aiChatPlaceholder,
                            hintStyle: R9Type.body.copyWith(color: ds.faint),
                            filled: true,
                            fillColor: ds.surface2,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                ds.r(R9Size.r4),
                              ),
                              borderSide: BorderSide(color: ds.line),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                ds.r(R9Size.r4),
                              ),
                              borderSide: BorderSide(color: ds.primary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      R9Button(
                        label: r9s.aiChatSend,
                        icon: Icons.arrow_upward,
                        variant: R9ButtonVariant.primary,
                        onPressed: _chatBusy
                            ? null
                            : () => _sendChat(onlineState),
                      ),
                    ],
                  ),
                  if (!compact) ...[
                    const SizedBox(height: 5),
                    Text(
                      r9s.aiChatSendHint,
                      style: R9Type.micro.copyWith(
                        fontSize: 11,
                        color: ds.faint,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
