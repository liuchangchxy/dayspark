import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/desktop_widget_provider.dart';
import '../../../../l10n/r9_desktop_widget_strings.dart';
import '../../desktop_widget/desktop_widget_runtime.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// The Settings · 通用 entry for the Windows desktop floating widget (桌面悬浮窗).
///
/// Windows-only: the floating window is owned by the Windows runner. Hidden
/// on every other platform (and on web, where `isWindows` is false).
///
/// P3-1: besides the master switch the entry lists the up-to-three floating
/// panels with a show/hide switch and a remove action, and offers "Add
/// desktop widget" while a slot is free. Each panel has its own id, its own
/// remembered geometry and pin state, and closes on its own.
class R9DesktopWidgetSettingsEntry extends ConsumerWidget {
  const R9DesktopWidgetSettingsEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(desktopWidgetSupportedProvider)) {
      return const SizedBox.shrink();
    }
    final t = R9DesktopWidgetStrings(Localizations.localeOf(context));
    final enabled = ref.watch(desktopWidgetEnabledProvider);
    final state = ref.watch(desktopWidgetStateProvider);
    final loaded = ref.watch(desktopWidgetLoadedProvider);
    final opacity = ref.watch(desktopWidgetOpacityProvider);
    final opacityNotifier = ref.read(desktopWidgetOpacityProvider.notifier);
    final instances = state.instances;
    final canAdd = state.nextInstanceId() != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        R9SectionHead(label: t.section),
        R9SettingsCard(
          children: [
            R9SettingsToggleRow(
              key: const ValueKey('settings:desktop-widget'),
              label: t.toggle,
              description: t.toggleDesc,
              value: enabled,
              divider: loaded,
              onChanged: (value) =>
                  ref.read(desktopWidgetEnabledProvider.notifier).set(value),
            ),
            if (loaded)
              for (final instance in instances)
                _DesktopWidgetInstanceRow(
                  key: ValueKey(
                    'settings:desktop-widget:instance:${instance.id}',
                  ),
                  instance: instance,
                  enabled: enabled,
                  label: t.instanceLabel(desktopWidgetSlotFor(instance.id) + 1),
                  showLabel: t.showInstance,
                  hideLabel: t.hideInstance,
                  removeLabel: t.removeInstance,
                  onVisibleChanged: enabled
                      ? (value) {
                          final runtime = ref.read(desktopWidgetRuntimeProvider);
                          runtime.setInstanceVisible(instance.id, value);
                        }
                      : null,
                  onRemove: enabled
                      ? () => _confirmRemove(
                          context,
                          ref,
                          t,
                          instance.id,
                        )
                      : null,
                ),
          ],
        ),
        if (loaded) ...[
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: R9Button(
              key: const ValueKey('settings:desktop-widget:add'),
              label: canAdd ? t.addInstance : t.instanceLimit,
              icon: Icons.add,
              variant: R9ButtonVariant.standard,
              small: true,
              onPressed: canAdd && enabled
                  ? () {
                      final runtime = ref.read(desktopWidgetRuntimeProvider);
                      runtime.addInstance();
                    }
                  : null,
            ),
          ),
        ],
        if (loaded)
          _DesktopWidgetOpacityRow(
            opacity: opacity,
            label: t.opacityLabel,
            description: t.opacityDescription,
            decreaseLabel: t.reduceOpacity,
            increaseLabel: t.increaseOpacity,
            resetLabel: t.resetOpacity,
            onPreview: opacityNotifier.preview,
            onChanged: opacityNotifier.set,
            readPersistVersion: () => opacityNotifier.persistVersion,
            onDisposePreview: opacityNotifier.commitPreviewIfUnchanged,
          ),
        if (loaded && !enabled) R9SettingsNote(t.disabledHint),
        R9SettingsNote(t.note),
      ],
    );
  }

  /// Removing a panel forgets its geometry and closes its window, so ask
  /// first; the row actions are disabled while the master switch is off.
  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    R9DesktopWidgetStrings t,
    String id,
  ) async {
    final confirmed = await r9Confirm(
      context,
      title: t.removeInstanceTitle,
      body: t.removeInstanceBody,
      confirmLabel: t.removeInstance,
      danger: true,
    );
    if (!confirmed) return;
    ref.read(desktopWidgetRuntimeProvider).removeInstance(id);
  }
}

class _DesktopWidgetInstanceRow extends StatelessWidget {
  const _DesktopWidgetInstanceRow({
    super.key,
    required this.instance,
    required this.enabled,
    required this.label,
    required this.showLabel,
    required this.hideLabel,
    required this.removeLabel,
    required this.onVisibleChanged,
    required this.onRemove,
  });

  final DesktopWidgetInstance instance;
  final bool enabled;
  final String label;
  final String showLabel;
  final String hideLabel;
  final String removeLabel;
  final ValueChanged<bool>? onVisibleChanged;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.lineSoft)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: R9Type.fieldLabel.copyWith(fontSize: 13, color: ds.ink),
            ),
          ),
          R9IconButton(
            key: ValueKey('settings:desktop-widget:remove:${instance.id}'),
            icon: Icons.delete_outline,
            tooltip: removeLabel,
            iconSize: 17,
            onPressed: enabled ? onRemove : null,
          ),
          const SizedBox(width: 4),
          Semantics(
            label: instance.visible ? hideLabel : showLabel,
            button: true,
            child: R9Switch(
              key: ValueKey('settings:desktop-widget:visible:${instance.id}'),
              value: instance.visible,
              enabled: enabled,
              onChanged: enabled ? onVisibleChanged : null,
            ),
          ),
        ],
      ),
    );
  }
}


/// Continuous opacity slider (25..100%) shared by every floating panel.
/// The slider is always enabled so the user can pre-set transparency even
/// while the master switch is off; native windows pick it up on next show.
class _DesktopWidgetOpacityRow extends StatefulWidget {
  const _DesktopWidgetOpacityRow({
    required this.opacity,
    required this.label,
    required this.description,
    required this.decreaseLabel,
    required this.increaseLabel,
    required this.resetLabel,
    required this.onPreview,
    required this.onChanged,
    required this.readPersistVersion,
    required this.onDisposePreview,
  });

  final int opacity;
  final String label;
  final String description;
  final String decreaseLabel;
  final String increaseLabel;
  final String resetLabel;
  final ValueChanged<int> onPreview;
  final ValueChanged<int> onChanged;
  final int Function() readPersistVersion;
  final void Function(int percent, int expectedPersistVersion) onDisposePreview;

  @override
  State<_DesktopWidgetOpacityRow> createState() =>
      _DesktopWidgetOpacityRowState();
}

class _DesktopWidgetOpacityRowState extends State<_DesktopWidgetOpacityRow> {
  bool _dragging = false;
  int? _pendingOpacity;
  int? _pendingPersistVersion;

  @override
  void dispose() {
    final pending = _pendingOpacity;
    final version = _pendingPersistVersion;
    _dragging = false;
    _pendingOpacity = null;
    _pendingPersistVersion = null;
    if (pending != null && version != null) {
      widget.onDisposePreview(pending, version);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    const min = kDesktopWidgetMinOpacityPercent;
    const max = kDesktopWidgetMaxOpacityPercent;
    final safe = widget.opacity.clamp(min, max);
    return Semantics(
      label: widget.label,
      child: Container(
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 6),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: ds.lineSoft)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.label,
                        style: R9Type.fieldLabel.copyWith(
                          fontSize: 13,
                          color: ds.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.description,
                        style: R9Type.meta.copyWith(color: ds.muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '$safe%',
                  key: const ValueKey('settings:desktop-widget:opacity-value'),
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 13,
                    color: ds.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                TextButton(
                  key: const ValueKey('settings:desktop-widget:opacity-reset'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: safe == max ? null : () => widget.onChanged(max),
                  child: Text(
                    widget.resetLabel,
                    style: R9Type.micro.copyWith(
                      fontSize: 11,
                      color: safe == max ? ds.faint : ds.primary,
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: [
                R9IconButton(
                  key: const ValueKey('settings:desktop-widget:opacity-dec'),
                  icon: Icons.remove,
                  tooltip: widget.decreaseLabel,
                  size: 32,
                  iconSize: 14,
                  onPressed: safe <= min
                      ? null
                      : () => widget.onChanged(safe - 5),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      activeTrackColor: ds.primary,
                      inactiveTrackColor: ds.line,
                      thumbColor: ds.primary,
                      overlayColor: ds.primarySoft,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 7,
                        elevation: 0,
                        pressedElevation: 0,
                      ),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 14),
                      tickMarkShape:
                          const RoundSliderTickMarkShape(tickMarkRadius: 0),
                    ),
                    child: Slider(
                      key: const ValueKey('settings:desktop-widget:opacity-slider'),
                      min: min.toDouble(),
                      max: max.toDouble(),
                      divisions: max - min,
                      value: safe.toDouble(),
                      label: '$safe%',
                      onChangeStart: (_) {
                        _dragging = true;
                        _pendingOpacity = null;
                        _pendingPersistVersion = null;
                      },
                      onChanged: (value) {
                        final next = value.round();
                        if (_dragging) {
                          _pendingOpacity = next;
                          _pendingPersistVersion = widget.readPersistVersion();
                          widget.onPreview(next);
                        } else {
                          _pendingOpacity = null;
                          _pendingPersistVersion = null;
                          widget.onChanged(next);
                        }
                      },
                      onChangeEnd: (value) {
                        _dragging = false;
                        _pendingOpacity = null;
                        _pendingPersistVersion = null;
                        widget.onChanged(value.round());
                      },
                    ),
                  ),
                ),
                R9IconButton(
                  key: const ValueKey('settings:desktop-widget:opacity-inc'),
                  icon: Icons.add,
                  tooltip: widget.increaseLabel,
                  size: 32,
                  iconSize: 14,
                  onPressed: safe >= max
                      ? null
                      : () => widget.onChanged(safe + 5),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
