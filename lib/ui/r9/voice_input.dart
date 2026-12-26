import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/voice_target.dart';
import '../../l10n/r9_voice_strings.dart';
import 'primitives.dart';
import 'tokens.dart';

export '../../core/utils/voice_target.dart';

/// Resolved once per scope; tests override it to exercise web/desktop copy.
final r9VoiceTargetProvider = Provider<R9VoiceTarget>(
  (ref) => r9VoiceTarget(),
);

/// Mic entry beside a capture/composer title field. It is an explanatory
/// affordance, not a recorder: tapping it only reveals [R9VoiceHint] and
/// returns focus to the field so the platform keyboard or Win+H can type.
class R9VoiceInputButton extends StatelessWidget {
  const R9VoiceInputButton({
    super.key,
    required this.onPressed,
    this.compact = false,
  });

  final VoidCallback onPressed;

  /// Inside the 420x180 compact L0 window, matching its 36px close control.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = R9VoiceStrings(Localizations.localeOf(context));
    return R9IconButton(
      icon: Icons.mic_none,
      iconSize: compact ? 14 : 16,
      size: compact ? 36 : R9Size.touchTarget,
      tooltip: s.voiceInput,
      onPressed: onPressed,
    );
  }
}

/// Platform-specific, non-modal guidance shown after tapping the mic entry.
/// It never displays a recording state and never requests microphone access.
class R9VoiceHint extends ConsumerWidget {
  const R9VoiceHint({
    super.key,
    required this.mobile,
    required this.onDismiss,
  });

  final bool mobile;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final s = R9VoiceStrings(Localizations.localeOf(context));
    final target = ref.watch(r9VoiceTargetProvider);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        mobile ? 16 : 12,
        0,
        mobile ? 16 : 12,
        6,
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 2, 2, 2),
        decoration: BoxDecoration(
          color: ds.primarySoft,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        ),
        child: Row(
          children: [
            Icon(Icons.keyboard_voice_outlined, size: 13, color: ds.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                s.voiceHintFor(target),
                style: R9Type.micro.copyWith(color: ds.ink2),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: ds.primary,
                textStyle: R9Type.micro,
              ),
              onPressed: onDismiss,
              child: Text(
                s.gotIt,
                style: R9Type.micro.copyWith(color: ds.primary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
