import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/r9_ai_strings.dart';
import '../../../l10n/r9_strings.dart';
import '../primitives.dart';
import '../tokens.dart';
import 'ai_proposal.dart';

/// Shared visual building blocks for [R9AiPage].
///
/// Kept separate from the page state machine so the layout stays calm,
/// paper-like, and responsive across wide desktops, short viewports and phones.

/// Extracts a safe host label (no path, query, or secret) from an endpoint URL.
String? r9AiEndpointHost(String baseUrl) {
  final uri = Uri.tryParse(baseUrl.trim());
  if (uri == null || uri.host.isEmpty) return null;
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

/// Compact pill showing a status dot or icon with a concise label.
class R9AiPill extends StatelessWidget {
  const R9AiPill({
    super.key,
    required this.label,
    this.dotColor,
    this.icon,
    this.foreground,
    this.background,
    this.borderColor,
    this.maxWidth,
  });

  final String label;
  final Color? dotColor;
  final IconData? icon;
  final Color? foreground;
  final Color? background;
  final Color? borderColor;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final fg = foreground ?? ds.ink2;
    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background ?? ds.surface2,
        border: Border.all(color: borderColor ?? ds.line),
        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            Icon(icon, size: 12.5, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.meta.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
    if (maxWidth == null) return pill;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth!),
      child: pill,
    );
  }
}

/// Hairline context strip naming the active layer's data boundary or online
/// configuration state, with optional saved-model pill, tint, and trailing
/// action.
class R9AiContextStrip extends StatelessWidget {
  const R9AiContextStrip({
    super.key,
    required this.icon,
    required this.badgeLabel,
    required this.note,
    this.accentColor,
    this.backgroundColor,
    this.borderColor,
    this.badgeTrailing,
    this.trailing,
    this.compact = false,
  });

  final IconData icon;
  final String badgeLabel;
  final String note;
  final Color? accentColor;
  final Color? backgroundColor;
  final Color? borderColor;
  final Widget? badgeTrailing;
  final Widget? trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final tone = accentColor ?? ds.ink2;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 12,
        vertical: compact ? 7 : 9,
      ),
      decoration: BoxDecoration(
        color: backgroundColor ?? ds.surface2,
        border: Border.all(color: borderColor ?? ds.line),
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide =
              constraints.maxWidth >= 560 &&
              trailing != null &&
              badgeTrailing == null;
          final badge = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: tone),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  badgeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.meta.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: tone,
                  ),
                ),
              ),
            ],
          );
          final noteText = Text(
            note,
            style: R9Type.micro.copyWith(
              fontSize: 11.5,
              height: 1.45,
              color: ds.muted,
            ),
          );
          if (wide) {
            return Row(
              children: [
                badge,
                const SizedBox(width: 10),
                Container(width: 1, height: 14, color: ds.line),
                const SizedBox(width: 10),
                Expanded(child: noteText),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: constraints.maxWidth * 0.45,
                  ),
                  child: trailing!,
                ),
              ],
            );
          }
          if (constraints.maxWidth >= 560 && badgeTrailing != null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [badge, badgeTrailing!],
                      ),
                    ),
                    if (trailing != null) ...[
                      const SizedBox(width: 10),
                      trailing!,
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                noteText,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  badge,
                  if (badgeTrailing != null) badgeTrailing!,
                  if (trailing != null) trailing!,
                ],
              ),
              const SizedBox(height: 4),
              noteText,
            ],
          );
        },
      ),
    );
  }
}

/// Side-by-side (desktop) or stacked (phone) summary contrasting local
/// deterministic proposals with online remote chat.
class R9AiCapabilityCompare extends StatelessWidget {
  const R9AiCapabilityCompare({
    super.key,
    required this.onlineActive,
  });

  final bool onlineActive;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final localCard = _CapabilityCard(
      icon: Icons.bolt_outlined,
      title: r9s.aiCompareLocalTitle,
      body: r9s.aiCompareLocalBody,
      accent: ds.ok,
      active: true,
    );
    final onlineCard = _CapabilityCard(
      icon: Icons.chat_bubble_outline,
      title: r9s.aiCompareOnlineTitle,
      body: r9s.aiCompareOnlineBody,
      accent: onlineActive ? ds.primary : ds.muted,
      active: onlineActive,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 520) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: localCard),
              const SizedBox(width: 10),
              Expanded(child: onlineCard),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            localCard,
            const SizedBox(height: 8),
            onlineCard,
          ],
        );
      },
    );
  }
}

class _CapabilityCard extends StatelessWidget {
  const _CapabilityCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.accent,
    required this.active,
  });

  final IconData icon;
  final String title;
  final String body;
  final Color accent;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: active ? ds.surface : ds.surface2,
        border: Border.all(color: active ? ds.line : ds.lineSoft),
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: accent),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: R9Type.meta.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ds.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: R9Type.micro.copyWith(
                    fontSize: 11.5,
                    height: 1.45,
                    color: ds.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Structured calm state card for gated, loading, and error states.
class R9AiStatePanel extends StatelessWidget {
  const R9AiStatePanel({
    super.key,
    required this.title,
    required this.body,
    this.icon,
    this.iconColor,
    this.loading = false,
    this.note,
    this.footer,
    this.action,
  });

  final String title;
  final String body;
  final IconData? icon;
  final Color? iconColor;
  final bool loading;
  final String? note;
  final Widget? footer;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final tone = iconColor ?? ds.muted;
    return R9Surface(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tone.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                ),
                alignment: Alignment.center,
                child: loading
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tone,
                        ),
                      )
                    : Icon(icon ?? Icons.auto_awesome_outlined, size: 17, color: tone),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: R9Type.sectionTitle.copyWith(color: ds.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Text(
              body,
              style: R9Type.body.copyWith(
                fontSize: 13.5,
                height: 1.6,
                color: ds.muted,
              ),
            ),
          ),
          if (note != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: ds.surface2,
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                border: Border.all(color: ds.lineSoft),
              ),
              child: Text(
                note!,
                style: R9Type.micro.copyWith(
                  fontSize: 12,
                  color: ds.ink2,
                  height: 1.45,
                ),
              ),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 14), action!],
          if (footer != null) ...[const SizedBox(height: 16), footer!],
        ],
      ),
    );
  }
}

/// Tappable starter prompt card for ready online chat empty states.
/// Always fills the composer rather than sending automatically.
class R9AiPromptCard extends StatelessWidget {
  const R9AiPromptCard({
    super.key,
    required this.label,
    required this.prompt,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final String prompt;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Material(
      color: ds.surface,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
        hoverColor: ds.surface2,
        child: Container(
          padding: EdgeInsets.fromLTRB(
            12,
            compact ? 9 : 11,
            12,
            compact ? 9 : 11,
          ),
          decoration: BoxDecoration(
            border: Border.all(color: ds.line),
            borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.meta.copyWith(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: ds.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.north_west,
                    size: 13,
                    color: ds.faint,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                prompt,
                maxLines: compact ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: R9Type.micro.copyWith(
                  fontSize: 12,
                  height: 1.45,
                  color: ds.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact tappable example chip for local proposal input.
class R9AiExampleChip extends StatelessWidget {
  const R9AiExampleChip({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Material(
      color: ds.surface2,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        hoverColor: ds.surface3,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: Border.all(color: ds.line),
            borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_circle_outline, size: 13, color: ds.muted),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(fontSize: 12, color: ds.ink2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Conversation bubble with clear role cue and integrated error retry state.
class R9AiChatBubble extends StatelessWidget {
  const R9AiChatBubble({
    super.key,
    required this.role,
    required this.text,
    this.roleLabel,
    this.error = false,
    this.thinking = false,
    this.onRetry,
  });

  final String role;
  final String text;
  final String? roleLabel;
  final bool error;
  final bool thinking;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final mine = role == 'user';
    final maxBubbleWidth = context.r9Desktop ? 620.0 : 480.0;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxBubbleWidth),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
          decoration: BoxDecoration(
            color: error
                ? ds.dangerSoft
                : mine
                ? ds.primarySoft
                : ds.surface,
            border: Border.all(
              color: error
                  ? ds.danger.withValues(alpha: 0.45)
                  : mine
                  ? ds.primary.withValues(alpha: 0.25)
                  : ds.line,
            ),
            borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (roleLabel != null) ...[
                Text(
                  roleLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: error
                        ? ds.danger
                        : mine
                        ? ds.primary
                        : ds.muted,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (thinking)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.8,
                        color: ds.muted,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        text,
                        style: R9Type.body.copyWith(
                          fontSize: 13.5,
                          color: ds.muted,
                        ),
                      ),
                    ),
                  ],
                )
              else
                SelectableText(
                  text,
                  style: R9Type.body.copyWith(
                    fontSize: 13.5,
                    height: 1.6,
                    color: error ? ds.danger : ds.ink,
                  ),
                ),
              if (error) ...[
                const SizedBox(height: 4),
                Text(
                  r9s.aiChatFailedHint,
                  style: R9Type.micro.copyWith(
                    fontSize: 11.5,
                    height: 1.45,
                    color: ds.muted,
                  ),
                ),
                const SizedBox(height: 8),
                R9Button(
                  label: r9s.aiChatRetry,
                  icon: Icons.refresh,
                  small: true,
                  onPressed: onRetry,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// History card for one applied/skipped/undone local proposal batch.
class R9AiHistoryCard extends StatelessWidget {
  const R9AiHistoryCard({
    super.key,
    required this.record,
    required this.onUndo,
  });

  final R9ProposalRecord record;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(13, 11, 13, 10),
      decoration: BoxDecoration(
        color: ds.surface,
        border: Border.all(color: ds.line),
        borderRadius: BorderRadius.circular(ds.r(R9Size.r5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            record.query,
            style: R9Type.body.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: ds.ink,
            ),
          ),
          const SizedBox(height: 7),
          for (final item in record.items)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: ds.surface3,
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Text(
                      item.kindLabel,
                      style: R9Type.micro.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: ds.ink2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      item.text,
                      style: R9Type.micro.copyWith(
                        fontSize: 12,
                        color: ds.muted,
                        height: 1.5,
                      ),
                    ),
                  ),
                  if (_statusLabel(item.status) != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      _statusLabel(item.status)!,
                      style: R9Type.micro.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: _statusColor(ds, item.status),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                record.undone
                    ? r9s.aiItemRevoked
                    : (record.applied
                          ? r9s.aiItemApplied
                          : r9s.aiItemNotApplied),
                style: R9Type.micro.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: record.undone
                      ? ds.muted
                      : (record.applied ? ds.ok : ds.muted),
                ),
              ),
              const Spacer(),
              if (record.applied && !record.undone)
                R9Button(
                  label: r9s.aiUndoThis,
                  small: true,
                  variant: R9ButtonVariant.ghost,
                  onPressed: onUndo,
                ),
            ],
          ),
        ],
      ),
    );
  }

  String? _statusLabel(R9ProposalStatus status) => switch (status) {
    R9ProposalStatus.applied => null,
    R9ProposalStatus.skipped => r9s.aiItemSkipped,
    R9ProposalStatus.failed => r9s.aiItemFailed,
    R9ProposalStatus.revoked => r9s.aiItemRevoked,
    R9ProposalStatus.pending => null,
  };

  Color _statusColor(DsColors ds, R9ProposalStatus status) {
    return switch (status) {
      R9ProposalStatus.failed => ds.danger,
      R9ProposalStatus.revoked => ds.muted,
      R9ProposalStatus.skipped => ds.muted,
      _ => ds.muted,
    };
  }
}
