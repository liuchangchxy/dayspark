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
              divider: loaded && instances.isNotEmpty,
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
