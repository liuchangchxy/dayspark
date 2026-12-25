import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/desktop_widget_provider.dart';
import '../../../../l10n/r9_desktop_widget_strings.dart';
import '../../primitives.dart';
import 'settings_common.dart';

/// The Settings · 通用 entry for the Windows desktop floating widget (桌面悬浮窗).
///
/// Windows-only: the floating window is owned by the Windows runner. Hidden
/// on every other platform (and on web, where `isWindows` is false).
class R9DesktopWidgetSettingsEntry extends ConsumerWidget {
  const R9DesktopWidgetSettingsEntry({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(desktopWidgetSupportedProvider)) {
      return const SizedBox.shrink();
    }
    final t = R9DesktopWidgetStrings(Localizations.localeOf(context));
    final enabled = ref.watch(desktopWidgetEnabledProvider);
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
              divider: false,
              onChanged: (value) =>
                  ref.read(desktopWidgetEnabledProvider.notifier).set(value),
            ),
          ],
        ),
        R9SettingsNote(t.note),
      ],
    );
  }
}
