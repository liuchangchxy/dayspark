import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/shortcuts_provider.dart';
import '../../../../l10n/r9_shortcut_strings.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// The Settings · 通用 entry for the keyboard shortcut editor (R12 P3).
///
/// Desktop-only: it uses the same width breakpoint as the rest of the R9
/// desktop chrome, so the phone never shows a keyboard-only surface.
class R9ShortcutSettingsEntry extends ConsumerWidget {
  const R9ShortcutSettingsEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!context.r9Desktop) return const SizedBox.shrink();
    final t = R9ShortcutStrings(Localizations.localeOf(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SectionHead(label: t.section),
        R9SettingsNote(t.generalNote),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            key: const ValueKey('settings:shortcuts'),
            label: t.open,
            variant: R9ButtonVariant.standard,
            small: true,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const R9ShortcutSettingsPage(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Record-style editor for the in-app desktop shortcuts: N (new to-do), E
/// (new event), Ctrl/Cmd+K (search) and Esc (close / dismiss).
///
/// Every accepted recording is saved immediately to the local shortcut
/// provider, which the shell reads on each key press, so a change takes
/// effect without a restart. A combination owned by another action is
/// rejected with an inline message instead of being saved.
class R9ShortcutSettingsPage extends ConsumerStatefulWidget {
  const R9ShortcutSettingsPage({super.key});

  @override
  ConsumerState<R9ShortcutSettingsPage> createState() =>
      _R9ShortcutSettingsPageState();
}

class _R9ShortcutSettingsPageState
    extends ConsumerState<R9ShortcutSettingsPage> {
  final _focus = FocusNode(debugLabel: 'shortcuts-recording');
  ShortcutAction? _recording;
  String? _error;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  R9ShortcutStrings get _t => R9ShortcutStrings(Localizations.localeOf(context));

  void _startRecording(ShortcutAction action) {
    setState(() {
      _recording = action;
      _error = null;
    });
    _focus.requestFocus();
  }

  void _cancelRecording() {
    setState(() {
      _recording = null;
      _error = null;
    });
    // Keep the page's Focus node active so the Close shortcut still pops it.
    _focus.requestFocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final t = _t;
    final bindings = ref.read(shortcutBindingsProvider);
    final recording = _recording;
    if (recording == null) {
      // The page sits on its own route above the shell, so it mirrors the
      // shell's Close shortcut with a pop.
      if (event is KeyDownEvent &&
          shortcutMatches(
            ShortcutAction.close,
            bindings[ShortcutAction.close]!,
            event,
            HardwareKeyboard.instance,
          )) {
        Navigator.of(context).maybePop();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    // Consume every event while recording so no modifier or repeat leaks to
    // another handler.
    if (event is! KeyDownEvent) return KeyEventResult.handled;
    if (isShortcutModifierKey(event.logicalKey)) return KeyEventResult.handled;
    final hardware = HardwareKeyboard.instance;
    final primary = hardware.isControlPressed || hardware.isMetaPressed;
    final alt = hardware.isAltPressed;
    final shift = hardware.isShiftPressed;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        !primary &&
        !alt &&
        !shift) {
      _cancelRecording();
      return KeyEventResult.handled;
    }
    final candidate = ShortcutBinding(
      key: event.logicalKey,
      primary: primary,
      alt: alt,
      shift: shift,
    );
    final issue = validateShortcutBinding(recording, candidate);
    if (issue != null) {
      setState(() => _error = t.issue(issue));
      return KeyEventResult.handled;
    }
    _apply(recording, candidate);
    return KeyEventResult.handled;
  }

  Future<void> _apply(ShortcutAction action, ShortcutBinding binding) async {
    final conflict = await ref
        .read(shortcutBindingsProvider.notifier)
        .update(action, binding);
    if (!mounted) return;
    if (conflict != null) {
      final t = _t;
      setState(() => _error = t.conflict(t.actionLabel(conflict)));
      return;
    }
    setState(() {
      _recording = null;
      _error = null;
    });
    _focus.requestFocus();
  }

  Future<void> _reset() async {
    await ref.read(shortcutBindingsProvider.notifier).resetToDefaults();
    if (!mounted) return;
    setState(() {
      _recording = null;
      _error = null;
    });
    _focus.requestFocus();
    r9Toast(context, _t.resetDone);
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    final t = _t;
    final bindings = ref.watch(shortcutBindingsProvider);
    final desktop = context.r9Desktop;
    return Scaffold(
      backgroundColor: ds.bg,
      body: SafeArea(
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: R9SettingsScroll(
            children: [
              Row(
                children: [
                  R9IconButton(
                    key: const ValueKey('shortcuts:back'),
                    icon: Icons.arrow_back,
                    iconSize: 18,
                    tooltip: s.back,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: R9SettingsHeader(title: t.title, intro: t.intro),
                  ),
                ],
              ),
              if (!desktop)
                R9SettingsNote(t.note)
              else ...[
                R9SectionHead(label: t.section),
                R9SettingsCard(
                  children: [
                    for (var i = 0; i < ShortcutAction.values.length; i++)
                      _ShortcutRow(
                        action: ShortcutAction.values[i],
                        binding: bindings[ShortcutAction.values[i]]!,
                        recording: _recording == ShortcutAction.values[i],
                        customized:
                            bindings[ShortcutAction.values[i]] !=
                            defaultShortcutBindings[ShortcutAction.values[i]],
                        onRecord: () =>
                            _startRecording(ShortcutAction.values[i]),
                        onCancel: _cancelRecording,
                        divider: i < ShortcutAction.values.length - 1,
                      ),
                  ],
                ),
                if (_error != null)
                  R9SettingsNote(_error!, tone: R9SettingsNoteTone.danger),
                R9SettingsNote(t.note),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: R9Button(
                    key: const ValueKey('shortcuts:reset'),
                    label: t.reset,
                    variant: R9ButtonVariant.ghost,
                    small: true,
                    onPressed: _reset,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({
    required this.action,
    required this.binding,
    required this.recording,
    required this.customized,
    required this.onRecord,
    required this.onCancel,
    required this.divider,
  });

  final ShortcutAction action;
  final ShortcutBinding binding;
  final bool recording;
  final bool customized;
  final VoidCallback onRecord;
  final VoidCallback onCancel;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final t = R9ShortcutStrings(Localizations.localeOf(context));
    return Container(
      key: ValueKey('shortcuts:row:${action.name}'),
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      decoration: BoxDecoration(
        border: divider
            ? Border(bottom: BorderSide(color: ds.lineSoft))
            : null,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        t.actionLabel(action),
                        style: R9Type.fieldLabel.copyWith(
                          fontSize: 13,
                          color: ds.ink,
                        ),
                      ),
                    ),
                    if (customized) ...[
                      const SizedBox(width: 6),
                      Text(
                        t.customizedBadge,
                        style: R9Type.micro.copyWith(color: ds.primary),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  t.actionDescription(action),
                  style: R9Type.meta.copyWith(color: ds.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (recording)
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                R9Button(
                  key: ValueKey('shortcuts:recording:${action.name}'),
                  label: t.recording,
                  variant: R9ButtonVariant.accent,
                  small: true,
                  onPressed: onCancel,
                ),
                const SizedBox(height: 4),
                Text(
                  t.recordingHint,
                  style: R9Type.micro.copyWith(color: ds.muted),
                ),
              ],
            )
          else
            R9Button(
              key: ValueKey('shortcuts:binding:${action.name}'),
              label: shortcutBindingLabel(binding),
              variant: R9ButtonVariant.standard,
              small: true,
              onPressed: onRecord,
            ),
        ],
      ),
    );
  }
}
