import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/r9_strings.dart';
import 'primitives.dart';
import 'state.dart';
import 'tokens.dart';

/// One global AI assistant entry shared by the desktop top bar and every
/// mobile top-level page header.
///
/// It stays visible on every platform so the assistant is always one click
/// away: before configuration the AI page guides the user to Settings, and
/// while the assistant switch is off the page keeps the switch and config
/// reachable.
class R9AiEntryButton extends ConsumerWidget {
  const R9AiEntryButton({super.key, this.desktop = false});

  final bool desktop;

  void _open(WidgetRef ref) {
    ref.read(r9WorkspaceProvider.notifier).openOverlay(R9Overlay.ai);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!desktop) {
      return R9IconButton(
        key: const ValueKey('r9-ai-entry'),
        icon: Icons.auto_awesome_outlined,
        size: R9Size.touchTarget,
        iconSize: 18,
        tooltip: r9s.aiAssistant,
        onPressed: () => _open(ref),
      );
    }
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(left: 8, right: 10),
      child: Tooltip(
        message: r9s.aiAssistant,
        child: InkWell(
          key: const ValueKey('r9-ai-entry'),
          onTap: () => _open(ref),
          borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: ds.surface,
              border: Border.all(color: ds.line),
              borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome_outlined, size: 12, color: ds.primary),
                const SizedBox(width: 5),
                Text('AI', style: R9Type.meta.copyWith(color: ds.ink2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
