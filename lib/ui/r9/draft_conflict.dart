import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/r9_strings.dart';
import 'composer_draft.dart';
import 'state.dart';
import 'tokens.dart';

/// R9.1 §6.7 / §6.8: user's answer when an explicit new entry meets a
/// non-empty live draft.
enum R9DraftChoice { keep, replace }

/// Resolves [R9DraftChoice.keep] by expanding the full composer (clearing any
/// suspended L0 capture flags) and closing workspace overlays such as Search.
void keepR9Draft(WidgetRef ref) {
  final draft = ref.read(r9ComposerProvider);
  if (draft != null &&
      (draft.capture || draft.captureResumed || draft.captureDate != null)) {
    ref.read(r9ComposerProvider.notifier).update(
          (d) => d.copyWith(
            capture: false,
            captureResumed: false,
            captureDate: null,
          ),
        );
  }
  ref.read(r9ComposerOpenProvider.notifier).state = true;
  ref.read(r9WorkspaceProvider.notifier).closeOverlay();
}

/// Shared confirmation used by Search creation and non-L0 deep links.
/// Closing the dialog cancels the new entry and leaves the draft untouched.
Future<R9DraftChoice?> confirmR9DraftReplacement(BuildContext context) {
  return showDialog<R9DraftChoice>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: dialogContext.r9.surface,
      title: Text(r9s.draftExistsTitle, style: R9Type.sheetTitle),
      content: Text(
        r9s.draftExistsBody,
        style: R9Type.body.copyWith(color: dialogContext.r9.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(r9s.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(R9DraftChoice.keep),
          child: Text(r9s.keepDraft),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(dialogContext).pop(R9DraftChoice.replace),
          child: Text(
            r9s.discardAndNew,
            style: TextStyle(color: dialogContext.r9.danger),
          ),
        ),
      ],
    ),
  );
}
