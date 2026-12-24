import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../data/local/database/app_database.dart';
import '../../../../domain/providers/todo_templates_provider.dart';
import '../../../../domain/records/todo_template.dart';
import '../../../../l10n/r9_editor_strings.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../data.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import '../templates.dart';
import 'settings_common.dart';
import 'settings_undo.dart';

/// Settings · 待办模板 (R12 #3). Lists active templates, opens the shared
/// editor, and deletes with an undo window that restores the same row.
class R9TemplateSettingsPage extends ConsumerWidget {
  const R9TemplateSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.r9s;
    final l = R9EditorStrings(Localizations.localeOf(context));
    final templatesAsync = ref.watch(todoTemplatesProvider);
    final calendars = ref.watch(r9CalendarsProvider);
    final calendarNames = {for (final c in calendars.values) c.id: c.name};
    String? defaultCalendarName;
    for (final calendar in calendars.values) {
      if (calendar.isDefault) {
        defaultCalendarName = calendar.name;
        break;
      }
    }

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.templatesTitle, intro: s.templatesIntro),
        R9SectionHead(label: s.allTemplates),
        R9SettingsAsyncBody<List<TodoTemplate>>(
          value: templatesAsync,
          onRetry: () => ref.invalidate(todoTemplatesProvider),
          builder: (templates) {
            if (templates.isEmpty) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  R9EmptyState(
                    title: s.noTemplates,
                    body: s.templateEmptyHint,
                    compact: true,
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: R9Button(
                      label: s.newTemplate,
                      icon: Icons.add,
                      onPressed: () => _openEditor(context, ref),
                    ),
                  ),
                ],
              );
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                R9SettingsCard(
                  children: [
                    for (var i = 0; i < templates.length; i++)
                      _TemplateRow(
                        template: templates[i],
                        l: l,
                        s: s,
                        calendarName: _templateCalendarName(
                          templates[i],
                          calendarNames,
                          defaultCalendarName,
                          s,
                        ),
                        divider: i < templates.length - 1,
                        onTap: () => _openEditor(
                          context,
                          ref,
                          template: templates[i],
                        ),
                        onDelete: () =>
                            _confirmDelete(context, ref, templates[i]),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: R9Button(
                    label: s.newTemplate,
                    icon: Icons.add,
                    onPressed: () => _openEditor(context, ref),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    TodoTemplate? template,
  }) async {
    final l = R9EditorStrings(Localizations.localeOf(context));
    final saved = await showR9TemplateEditorSheet(
      context,
      ref,
      template: template,
    );
    if (saved == null || !context.mounted) return;
    r9Toast(
      context,
      template == null ? l.templateSaved(saved) : l.templateUpdated(saved),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TodoTemplate template,
  ) async {
    final s = context.r9s;
    final confirmed = await r9Confirm(
      context,
      title: s.deleteTemplate,
      body: s.templateDeleteBody(template.title),
      confirmLabel: s.delete,
      danger: true,
    );
    if (!confirmed || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ds = context.r9;
    final templateRef = r9CapturedContainer(context);
    final id = template.id;
    final title = template.title;
    try {
      await ref.read(deleteTodoTemplateProvider)(id);
      if (!context.mounted || messenger == null) return;
      r9UndoToastOn(
        messenger,
        ds,
        s,
        s.deletedTemplate(title),
        success: s.undoDone,
        undo: () async {
          final live =
              templateRef.read(todoTemplatesProvider).valueOrNull ?? const [];
          if (live.any((row) => row.id == id)) {
            return s.undoRestoreAgainDeleted(title);
          }
          try {
            await templateRef.read(restoreTodoTemplateProvider)(id);
            return null;
          } catch (error) {
            return s.undoFailed('$error');
          }
        },
      );
    } catch (error) {
      debugPrint('settings: delete template failed: $error');
      if (context.mounted) r9Toast(context, s.error);
    }
  }
}

String _templateCalendarName(
  TodoTemplate template,
  Map<int, String> calendarNames,
  String? defaultCalendarName,
  R9SettingsStrings s,
) {
  final id = template.calendarId;
  if (id != null && calendarNames.containsKey(id)) {
    return calendarNames[id]!;
  }
  return defaultCalendarName ?? s.templateDefaultCalendarName;
}

class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    required this.template,
    required this.l,
    required this.s,
    required this.calendarName,
    required this.divider,
    required this.onTap,
    required this.onDelete,
  });

  final TodoTemplate template;
  final R9EditorStrings l;
  final R9SettingsStrings s;
  final String calendarName;
  final bool divider;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final tagNames = decodeTemplateTags(template.tagsJson);
    final subtasks = decodeTemplateSubtasks(template.subtasksJson);
    final meta = <String>[
      r9TemplatePriorityLabel(l, template.priority),
      l.effortText(template.effortMinutes),
      calendarName,
      if (tagNames.isNotEmpty) s.templateTagCount(tagNames.length),
      if (subtasks.isNotEmpty) s.templateSubtaskCount(subtasks.length),
    ].join(' · ');
    return Container(
      decoration: BoxDecoration(
        border: divider ? Border(bottom: BorderSide(color: ds.lineSoft)) : null,
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 50),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            children: [
              Icon(Icons.bookmarks_outlined, size: 18, color: ds.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      template.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.fieldLabel.copyWith(
                        fontSize: 13.5,
                        color: ds.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.micro.copyWith(
                        color: ds.muted,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              R9IconButton(
                icon: Icons.delete_outline,
                iconSize: 16,
                tooltip: s.deleteTemplate,
                onPressed: onDelete,
              ),
              Icon(Icons.chevron_right, size: 14, color: ds.faint),
            ],
          ),
        ),
      ),
    );
  }
}
