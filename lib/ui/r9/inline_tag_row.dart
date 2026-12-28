import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/r9_strings.dart';
import 'data.dart';
import 'inline_tags.dart';
import 'primitives.dart';
import 'tokens.dart';

/// Title-field companion for inline `#tag` input: shows completed tags as
/// removable chips and, while the caret sits in a `#partial` token, offers
/// matching existing tags plus creating a new one. Selecting a suggestion only
/// edits the text; tags are resolved and written on submit.
class R9InlineTagRow extends ConsumerWidget {
  const R9InlineTagRow({
    super.key,
    required this.controller,
    required this.draftTitle,
    required this.onTitleChanged,
    required this.mobile,
  });

  final TextEditingController controller;

  /// The draft's current title; watched so the row rebuilds on typing.
  final String draftTitle;
  final ValueChanged<String> onTitleChanged;
  final bool mobile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final s = r9s;
    final completed = r9CompletedInlineTags(draftTitle);
    final query = r9InlineTagQuery(draftTitle);
    if (completed.isEmpty && query == null) return const SizedBox.shrink();
    final tags = ref.watch(r9TagsProvider);
    final lowerQuery = query?.toLowerCase() ?? '';
    final matches = query == null
        ? const <String>[]
        : [
            for (final tag in tags)
              if (lowerQuery.isEmpty ||
                  tag.name.toLowerCase().contains(lowerQuery))
                tag.name,
          ].take(6).toList();
    final hasExact =
        query != null &&
        tags.any((tag) => tag.name.toLowerCase() == lowerQuery);
    final showCreate = query != null && query.isNotEmpty && !hasExact;

    void pick(String? name) {
      final next = r9CompleteInlineTag(controller.text, name);
      controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      onTitleChanged(next);
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(mobile ? 16 : 12, 0, mobile ? 16 : 12, 4),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final name in completed)
            R9Chip(
              key: ValueKey('inline-tag:$name'),
              label: '#$name',
              onRemove: () {
                final next = r9RemoveInlineTag(controller.text, name);
                controller.value = TextEditingValue(
                  text: next,
                  selection: TextSelection.collapsed(offset: next.length),
                );
                onTitleChanged(next);
              },
            ),
          if (query != null) ...[
            for (final name in matches)
              GestureDetector(
                key: ValueKey('inline-tag-suggest:$name'),
                onTap: () => pick(name),
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: ds.surface,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r2)),
                    border: Border.all(color: ds.line),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    '#$name',
                    style: R9Type.micro.copyWith(color: ds.ink2),
                  ),
                ),
              ),
            if (showCreate)
              GestureDetector(
                key: const ValueKey('inline-tag-create'),
                onTap: () => pick(query),
                child: Container(
                  height: 24,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: ds.primarySoft,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r2)),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    s.inlineTagCreate(query),
                    style: R9Type.micro.copyWith(color: ds.primary),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
