import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/providers/ai_provider.dart';
import '../../../../domain/providers/feature_flags_provider.dart';
import '../../../../l10n/r9_ai_settings_strings.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

enum _AiSettingsMode { overview, editor }

/// Settings · AI 助手.
///
/// The switch owns the online layer only (cloud generation and online chat);
/// local rule proposals never read it. Saving a configuration stores the
/// OpenAI-compatible endpoint, key and model on this device — it never proves
/// the endpoint is reachable and never flips the switch on.
///
/// A saved key may only be reused when the gateway address is unchanged after
/// normalizing trailing slashes. Changing the gateway requires explicitly
/// entering a key, so a credential is never sent to a different endpoint.
class R9AiSettings extends ConsumerStatefulWidget {
  const R9AiSettings({super.key});

  @override
  ConsumerState<R9AiSettings> createState() => _R9AiSettingsState();
}

class _R9AiSettingsState extends ConsumerState<R9AiSettings> {
  final _key = TextEditingController();
  final _base = TextEditingController(text: 'https://api.openai.com/v1');
  final _model = TextEditingController(text: 'gpt-4o-mini');

  _AiSettingsMode _mode = _AiSettingsMode.overview;
  String? _error;
  String? _verifyMessage;
  bool _verifyOk = false;
  bool _saving = false;
  bool _detecting = false;
  bool _verifying = false;
  bool _seedingText = false;

  R9AiSettingsStrings get _t =>
      R9AiSettingsStrings(Localizations.localeOf(context));

  @override
  void initState() {
    super.initState();
    _base.addListener(_onBaseChanged);
  }

  @override
  void dispose() {
    _base.removeListener(_onBaseChanged);
    _key.dispose();
    _base.dispose();
    _model.dispose();
    super.dispose();
  }

  void _onBaseChanged() {
    if (!_seedingText && mounted) setState(() {});
  }

  void _seedFields(AiConfig? existing) {
    _seedingText = true;
    _base.text = existing?.baseUrl ?? 'https://api.openai.com/v1';
    _model.text = existing?.model ?? 'gpt-4o-mini';
    _key.clear();
    _seedingText = false;
  }

  void _openEditor(AiConfig? existing) {
    _seedFields(existing);
    setState(() {
      _mode = _AiSettingsMode.editor;
      _error = null;
      _verifyMessage = null;
      _verifyOk = false;
    });
  }

  void _cancelEditor(AiConfig? existing) {
    _seedFields(existing);
    setState(() {
      _mode = _AiSettingsMode.overview;
      _error = null;
      _verifyMessage = null;
      _verifyOk = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.r9s;
    final ds = context.r9;
    final t = _t;
    final flags = ref.watch(featureFlagsProvider).valueOrNull;
    final enabled = flags?.isEnabled(FeatureFlag.aiAssistant) ?? false;
    final existingAsync = ref.watch(aiConfigProvider);
    final hasConfigError = existingAsync.hasError;
    // Never expose or reuse a cached config once the latest read failed.
    final existing = hasConfigError ? null : existingAsync.valueOrNull;

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.aiTitle, intro: s.aiIntro),
        R9SettingsCard(
          children: [
            R9SettingsToggleRow(
              label: s.enableAi,
              description: '${s.aiToggleScope}\n${s.aiToggleNote}',
              value: enabled,
              divider: false,
              onChanged: (value) => ref.read(setFeatureFlagProvider)(
                FeatureFlag.aiAssistant,
                value,
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        R9SectionHead(
          label: !hasConfigError && _mode == _AiSettingsMode.editor
              ? (existing == null ? t.newConfigTitle : t.editorTitle)
              : s.aiConfigTitle,
        ),
        if (existingAsync.isLoading && !existingAsync.hasValue)
          _loadingCard(t)
        else if (hasConfigError)
          _errorCard(t)
        else if (_mode == _AiSettingsMode.editor)
          _editorCard(context, s, t, ds, existing)
        else if (existing == null)
          _emptyCard(s, t)
        else
          _overviewCard(context, s, t, ds, existing, enabled),
        if (!enabled) R9SettingsNote(s.aiConfigDisabledNote),
        R9SettingsNote(s.aiConfigNote),
      ],
    );
  }

  Widget _loadingCard(R9AiSettingsStrings t) {
    return R9SettingsCard(
      padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 14),
      children: [
        Row(
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(t.loading, style: R9Type.body.copyWith(color: context.r9.muted)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _errorCard(R9AiSettingsStrings t) {
    return R9SettingsCard(
      padding: const EdgeInsets.fromLTRB(13, 14, 13, 14),
      children: [
        Text(t.loadFailed, style: R9Type.body.copyWith(color: context.r9.danger)),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            label: t.loadRetry,
            variant: R9ButtonVariant.ghost,
            small: true,
            onPressed: () {
              setState(() {
                _mode = _AiSettingsMode.overview;
                _error = null;
                _verifyMessage = null;
                _verifyOk = false;
              });
              ref.invalidate(aiConfigProvider);
            },
          ),
        ),
      ],
    );
  }

  Widget _emptyCard(R9SettingsStrings s, R9AiSettingsStrings t) {
    return R9SettingsCard(
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
      children: [
        Text(
          t.emptyNoConfig,
          style: R9Type.blockTitle.copyWith(color: context.r9.ink),
        ),
        const SizedBox(height: 6),
        Text(
          t.emptyNoConfigBody,
          style: R9Type.meta.copyWith(color: context.r9.muted, height: 1.6),
        ),
        const SizedBox(height: 14),
        _actionRow([
          R9Button(
            label: t.newConfig,
            icon: Icons.add,
            variant: R9ButtonVariant.primary,
            onPressed: () => _openEditor(null),
          ),
        ]),
      ],
    );
  }

  Widget _overviewCard(
    BuildContext context,
    R9SettingsStrings s,
    R9AiSettingsStrings t,
    DsColors ds,
    AiConfig existing,
    bool enabled,
  ) {
    final host = _safeHost(existing.baseUrl);
    final provider = _providerName(existing.baseUrl, s);
    return R9SettingsCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              enabled ? Icons.check_circle_outline : Icons.pause_circle_outline,
              size: 16,
              color: enabled ? ds.ok : ds.muted,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                t.overviewTitle,
                style: R9Type.blockTitle.copyWith(color: ds.ink),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: enabled ? ds.ok.withValues(alpha: 0.12) : ds.surface3,
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
              ),
              child: Text(
                enabled ? t.statusEnabled : t.statusDisabled,
                style: R9Type.micro.copyWith(
                  color: enabled ? ds.ok : ds.muted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          t.overviewSubtitle,
          style: R9Type.meta.copyWith(color: ds.muted, height: 1.55),
        ),
        const SizedBox(height: 10),
        R9Field(
          label: t.overviewProvider,
          value: host.isEmpty ? provider : '$provider · $host',
          minHeight: 42,
        ),
        R9Field(
          label: t.overviewModel,
          value: existing.model,
          minHeight: 42,
        ),
        R9Field(
          label: t.overviewKey,
          value: t.keySaved,
          minHeight: 42,
          mutedValue: true,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(Icons.radio_button_unchecked, size: 13, color: ds.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  enabled ? t.notConnected : t.statusOffNote,
                  style: R9Type.meta.copyWith(color: ds.muted, height: 1.5),
                ),
              ),
            ],
          ),
        ),
        if (_verifyMessage != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _verifyMessage!,
              style: R9Type.meta.copyWith(
                color: _verifyOk ? ds.ok : ds.danger,
                height: 1.5,
              ),
            ),
          ),
        _actionRow([
          R9Button(
            label: t.editConfig,
            icon: Icons.edit_outlined,
            onPressed: () => _openEditor(existing),
          ),
          R9Button(
            label: _verifying ? t.verifying : t.verify,
            icon: Icons.radar,
            onPressed: _verifying ? null : () => _verifySaved(existing),
          ),
          R9Button(
            label: s.clearConfig,
            variant: R9ButtonVariant.danger,
            onPressed: () => _clear(context, s, t),
          ),
        ]),
      ],
    );
  }

  Widget _editorCard(
    BuildContext context,
    R9SettingsStrings s,
    R9AiSettingsStrings t,
    DsColors ds,
    AiConfig? existing,
  ) {
    return R9SettingsCard(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 14),
      children: [
        R9Field(
          label: s.providerLabel,
          value: _providerName(_base.text, s),
          icon: Icons.chevron_right,
          onTap: () => _pickProvider(context),
        ),
        const SizedBox(height: 12),
        R9SettingsTextField(
          label: s.baseUrl,
          controller: _base,
          hint: 'https://api.openai.com/v1',
        ),
        const SizedBox(height: 12),
        R9SettingsTextField(
          label: s.apiKey,
          controller: _key,
          hint: existing == null ? 'sk-…' : t.keepKeyHint,
          obscure: true,
        ),
        const SizedBox(height: 12),
        R9SettingsTextField(
          label: s.model,
          controller: _model,
          hint: 'gpt-4o-mini',
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            label: _detecting ? s.detecting : s.detectModels,
            icon: Icons.radar,
            small: true,
            onPressed: _detecting ? null : () => _detectModels(existing),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: R9Type.meta.copyWith(color: ds.danger)),
        ],
        const SizedBox(height: 8),
        Text(t.editorNote, style: R9Type.meta.copyWith(color: ds.muted, height: 1.55)),
        const SizedBox(height: 14),
        _actionRow([
          R9Button(
            label: _saving ? s.saving : s.saveConfig,
            variant: R9ButtonVariant.primary,
            onPressed: _saving ? null : () => _save(existing),
          ),
          R9Button(
            label: t.cancelEdit,
            onPressed: _saving ? null : () => _cancelEditor(existing),
          ),
        ]),
      ],
    );
  }

  /// Desktop: one row of equal-width actions; phone: stacked full-width
  /// actions so long English labels never overflow a 360dp viewport.
  Widget _actionRow(List<R9Button> buttons) {
    if (context.r9Desktop) {
      return Row(
        children: [
          for (var i = 0; i < buttons.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(child: buttons[i]),
          ],
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < buttons.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: buttons[i]),
        ],
      ],
    );
  }

  static String _providerName(String base, R9SettingsStrings s) {
    final normalized = _normalized(base);
    for (final preset in kAiPresets) {
      if (_normalized(preset.baseUrl) == normalized) return preset.name;
    }
    return s.customProvider;
  }

  /// Shows only the host (and an explicit port) so credentials embedded in a
  /// URL — or the API key itself — are never rendered on the overview.
  static String _safeHost(String base) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '';
    }
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  static String _normalized(String value) {
    final trimmed = value.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Keys are bound to the gateway they were saved for; only trailing slashes
  /// are ignored when deciding whether that gateway is unchanged.
  static bool _sameGateway(String a, String b) =>
      _normalized(a) == _normalized(b);

  Future<void> _pickProvider(BuildContext context) async {
    final s = context.r9s;
    final picked = await showR9SettingsSheet<String>(
      context,
      title: s.chooseProvider,
      children: [
        for (final preset in kAiPresets)
          R9SettingsTaskCard(
            title: preset.name,
            description: preset.baseUrl,
            icon: Icons.cloud_outlined,
            onTap: () => Navigator.of(context).pop(preset.baseUrl),
          ),
        R9SettingsTaskCard(
          title: s.customProvider,
          description: s.baseUrl,
          icon: Icons.tune,
          onTap: () => Navigator.of(context).pop(''),
        ),
      ],
    );
    if (picked == null || !mounted) return;
    setState(() {
      _base.text = picked.isEmpty ? '' : picked;
      _error = null;
    });
  }

  Future<void> _detectModels(AiConfig? existing) async {
    final s = context.r9s;
    final t = _t;
    final enteredKey = _key.text.trim();
    final base = _base.text.trim();
    if (_safeHost(base).isEmpty) {
      setState(() => _error = t.invalidBaseUrl);
      return;
    }
    final key = enteredKey.isNotEmpty
        ? enteredKey
        : (existing != null && _sameGateway(base, existing.baseUrl)
            ? existing.apiKey
            : '');
    if (key.isEmpty) {
      setState(() => _error = enteredKey.isEmpty && existing != null
          ? t.apiKeyRequiredForNewBase
          : t.apiKeyRequired);
      r9Toast(context, s.detectNeedsKey);
      return;
    }
    setState(() {
      _detecting = true;
      _error = null;
    });
    final List<String> models;
    try {
      models = await ref.read(fetchModelsProvider)(base, key);
    } catch (error) {
      debugPrint('settings: detect models failed: ${error.runtimeType}');
      if (!mounted) return;
      setState(() => _detecting = false);
      r9Toast(context, s.detectFailed);
      return;
    }
    if (!mounted) return;
    setState(() => _detecting = false);
    if (models.isEmpty) {
      r9Toast(context, s.noModelsFound);
      return;
    }
    final picked = await showR9SettingsSheet<String>(
      context,
      title: s.detectedModels,
      children: [
        for (final model in models)
          R9SettingsTaskCard(
            title: model,
            description: base,
            icon: Icons.memory,
            onTap: () => Navigator.of(context).pop(model),
          ),
      ],
    );
    if (picked != null && mounted) {
      setState(() => _model.text = picked);
      r9Toast(context, s.modelSelected(picked));
    }
  }

  Future<void> _verifySaved(AiConfig existing) async {
    final t = _t;
    setState(() {
      _verifying = true;
      _verifyMessage = null;
      _verifyOk = false;
    });
    final List<String> models;
    try {
      models = await ref.read(fetchModelsProvider)(
        existing.baseUrl,
        existing.apiKey,
      );
    } catch (error) {
      debugPrint('settings: verify AI connection failed: ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        _verifying = false;
        _verifyMessage = t.verifyFailed;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _verifying = false;
      _verifyOk = true;
      _verifyMessage = models.isEmpty
          ? t.verifyEmpty
          : '${t.verifySuccess}${models.take(3).join(', ')}${models.length > 3 ? '…' : ''}';
    });
  }

  Future<void> _save(AiConfig? existing) async {
    final t = _t;
    var key = _key.text.trim();
    final base = _base.text.trim();
    if (_safeHost(base).isEmpty) {
      setState(() => _error = t.invalidBaseUrl);
      return;
    }
    // Reusing a saved key is only safe for the same normalized gateway.
    if (key.isEmpty &&
        existing != null &&
        _sameGateway(base, existing.baseUrl)) {
      key = existing.apiKey;
    }
    if (key.isEmpty) {
      setState(() => _error = existing != null
          ? t.apiKeyRequiredForNewBase
          : t.apiKeyRequired);
      return;
    }
    final model = _model.text.trim().isEmpty
        ? 'gpt-4o-mini'
        : _model.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(saveAiConfigProvider)(
        apiKey: key,
        baseUrl: base,
        model: model,
      );
      // Saving stores the endpoint only. The master switch above is the one
      // place that decides whether the online layer runs, so saving never
      // flips it on behind the user's back.
      if (!mounted) return;
      _key.clear();
      _seedFields(null);
      setState(() {
        _saving = false;
        _mode = _AiSettingsMode.overview;
        _verifyMessage = null;
        _verifyOk = false;
      });
      r9Toast(context, t.savedOn);
    } catch (error) {
      debugPrint('settings: save AI config failed: ${error.runtimeType}');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = t.saveFailed;
      });
    }
  }

  Future<void> _clear(BuildContext context, R9SettingsStrings s, R9AiSettingsStrings t) async {
    final confirmed = await r9Confirm(
      context,
      title: t.clearConfigTitle,
      body: t.clearConfigBody,
      confirmLabel: t.clearAction,
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
    try {
      await ref.read(deleteAiConfigProvider)();
      ref.invalidate(aiConfigProvider);
      final remaining = await ref.read(aiConfigProvider.future);
      if (!context.mounted) return;
      _seedFields(null);
      setState(() {
        _mode = remaining == null ? _AiSettingsMode.overview : _AiSettingsMode.editor;
        _error = null;
        _verifyMessage = null;
        _verifyOk = false;
      });
      r9Toast(context, s.configCleared);
    } catch (error) {
      debugPrint('settings: clear AI config failed: ${error.runtimeType}');
      if (context.mounted) r9Toast(context, t.clearFailed);
    }
  }
}
