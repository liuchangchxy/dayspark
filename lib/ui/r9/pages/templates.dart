import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/local/database/app_database.dart';
import '../../../domain/providers/todo_templates_provider.dart';
import '../../../domain/records/todo_template.dart';
import '../../../domain/utils/effort.dart';
import '../../../l10n/r9_editor_strings.dart';
import '../composer_draft.dart';
import '../data.dart';
import '../primitives.dart';
import '../tokens.dart';
import 'editors.dart';

/// R12 #3: the choice returned by the composer's "Save as template" dialog.
enum R9SaveTemplateChoice { saveNew, updateExisting, cancel }

class R9SaveTemplateResult {
  const R9SaveTemplateResult(this.choice, {this.title = ''});

  final R9SaveTemplateChoice choice;
  final String title;
}

String r9TemplatePriorityLabel(R9EditorStrings l, int priority) =>
    switch (priority) {
      0 => l.priorityNone,
      1 => l.priorityLow,
      2 => l.priorityMedium,
      _ => l.priorityHigh,
    };

/// The composer's "Fill from template" sheet. Picking a template closes the
/// sheet and reports it to [onPick]; [onManage] leaves for the settings page.
Future<void> showR9TemplatePickerSheet(
  BuildContext context,
  WidgetRef ref, {
  required ValueChanged<TodoTemplate> onPick,
  required VoidCallback onManage,
}) {
  return showR9Sheet<void>(
    context,
    desktopDialog: true,
    builder: (_) => _TemplatePickerBody(onPick: onPick, onManage: onManage),
  );
}

class _TemplatePickerBody extends ConsumerWidget {
  const _TemplatePickerBody({required this.onPick, required this.onManage});

  final ValueChanged<TodoTemplate> onPick;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = R9EditorStrings.of(context);
    final ds = context.r9;
    final templatesAsync = ref.watch(todoTemplatesProvider);
    final calendars = ref.watch(r9CalendarsProvider);
    final calendarNames = {for (final c in calendars.values) c.id: c.name};

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SheetHead(
          title: l.templatePickerTitle,
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: templatesAsync.when(
            data: (templates) {
              if (templates.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                  child: R9EmptyState(
                    title: l.templatePickerEmptyTitle,
                    body: l.templatePickerEmptyBody,
                    compact: true,
                  ),
                );
              }
              return ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                itemCount: templates.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: ds.lineSoft),
                itemBuilder: (context, index) {
                  final template = templates[index];
                  final rawCalendarId = template.calendarId;
                  final calendarName =
                      rawCalendarId != null &&
                          calendarNames.containsKey(rawCalendarId)
                      ? calendarNames[rawCalendarId]!
                      : l.templateCalendarDefault;
                  return _TemplatePickerRow(
                    template: template,
                    calendarName: calendarName,
                    onTap: () {
                      Navigator.of(context).pop();
                      onPick(template);
                    },
                  );
                },
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, _) => Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
              child: Text(
                l.templateLoadFailed,
                style: R9Type.body.copyWith(color: ds.danger),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: ds.ink2,
              ),
              onPressed: () {
                Navigator.of(context).pop();
                onManage();
              },
              icon: const Icon(Icons.tune, size: 16),
              label: Text(l.manageTemplates),
            ),
          ),
        ),
      ],
    );
  }
}

class _TemplatePickerRow extends StatelessWidget {
  const _TemplatePickerRow({
    required this.template,
    required this.calendarName,
    required this.onTap,
  });

  final TodoTemplate template;
  final String calendarName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final tagNames = decodeTemplateTags(template.tagsJson);
    final subtasks = decodeTemplateSubtasks(template.subtasksJson);
    final meta = <String>[
      r9TemplatePriorityLabel(l, template.priority),
      l.effortText(template.effortMinutes),
      calendarName,
      if (tagNames.isNotEmpty) l.templateTagCount(tagNames.length),
      if (subtasks.isNotEmpty) l.templateSubtaskCount(subtasks.length),
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              template.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: R9Type.fieldValue.copyWith(color: ds.ink),
            ),
            const SizedBox(height: 3),
            Text(
              meta,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: R9Type.micro.copyWith(color: ds.muted, fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// The composer's "Save as template" dialog. It only collects the name and
/// whether to update the currently bound template or save a new one; the
/// caller copies the draft fields and calls the provider.
Future<R9SaveTemplateResult?> showR9SaveTemplateDialog(
  BuildContext context,
  WidgetRef ref, {
  required R9ComposerDraft draft,
  int? appliedTemplateId,
  String? appliedTemplateTitle,
}) {
  return showDialog<R9SaveTemplateResult>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (_) => _SaveTemplateDialog(
      draft: draft,
      appliedTemplateId: appliedTemplateId,
      appliedTemplateTitle: appliedTemplateTitle,
    ),
  );
}

class _SaveTemplateDialog extends StatefulWidget {
  const _SaveTemplateDialog({
    required this.draft,
    this.appliedTemplateId,
    this.appliedTemplateTitle,
  });

  final R9ComposerDraft draft;
  final int? appliedTemplateId;
  final String? appliedTemplateTitle;

  @override
  State<_SaveTemplateDialog> createState() => _SaveTemplateDialogState();
}

class _SaveTemplateDialogState extends State<_SaveTemplateDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.draft.title.trim(),
  );
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit(R9SaveTemplateChoice choice) {
    if (_submitting) return;
    final l = R9EditorStrings.of(context);
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = l.templateNameRequired);
      return;
    }
    if (name.length > 200) {
      setState(() => _error = l.templateNameTooLong);
      return;
    }
    setState(() => _submitting = true);
    Navigator.of(context).pop(R9SaveTemplateResult(choice, title: name));
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final bound = widget.appliedTemplateId != null;
    return Dialog(
      backgroundColor: ds.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ds.r(R9Size.r6)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.saveTemplateTitle,
                  style: R9Type.sectionTitle.copyWith(color: ds.ink),
                ),
                const SizedBox(height: 12),
                _LabeledField(
                  label: l.templateNameLabel,
                  controller: _name,
                  hint: l.templateNameHint,
                  autofocus: true,
                  onSubmitted: (_) => _submit(
                    bound
                        ? R9SaveTemplateChoice.updateExisting
                        : R9SaveTemplateChoice.saveNew,
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: R9Type.meta.copyWith(color: ds.danger)),
                ],
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _submitting
                          ? null
                          : () => Navigator.of(context).pop(),
                      child: Text(l.cancel),
                    ),
                    if (bound)
                      R9Button(
                        label: l.saveAsNewTemplate,
                        onPressed: _submitting
                            ? null
                            : () => _submit(R9SaveTemplateChoice.saveNew),
                      ),
                    if (bound)
                      R9Button(
                        label: l.updateTemplateNamed(
                          widget.appliedTemplateTitle ?? widget.draft.title,
                        ),
                        variant: R9ButtonVariant.primary,
                        onPressed: _submitting
                            ? null
                            : () =>
                                  _submit(R9SaveTemplateChoice.updateExisting),
                      )
                    else
                      R9Button(
                        label: l.save,
                        variant: R9ButtonVariant.primary,
                        onPressed: _submitting
                            ? null
                            : () => _submit(R9SaveTemplateChoice.saveNew),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the template editor sheet. Saves through the template providers and
/// returns the saved template title, or null when cancelled.
Future<String?> showR9TemplateEditorSheet(
  BuildContext context,
  WidgetRef ref, {
  TodoTemplate? template,
}) {
  return showR9Sheet<String>(
    context,
    desktopDialog: true,
    enableDrag: false,
    builder: (_) => _TemplateEditorSheet(template: template),
  );
}

class _TemplateEditorSheet extends ConsumerStatefulWidget {
  const _TemplateEditorSheet({this.template});

  final TodoTemplate? template;

  @override
  ConsumerState<_TemplateEditorSheet> createState() =>
      _TemplateEditorSheetState();
}

class _TemplateEditorSheetState extends ConsumerState<_TemplateEditorSheet> {
  late final String _initialTitle = widget.template?.title ?? '';
  late final String _initialNotes = widget.template?.notes ?? '';
  late final int _initialPriority = widget.template?.priority ?? 0;
  late final int? _initialEffortMinutes = normalizeEffortMinutes(
    widget.template?.effortMinutes,
  );
  late final int? _initialCalendarId = widget.template?.calendarId;
  late final List<String> _initialTagNames = decodeTemplateTags(
    widget.template?.tagsJson,
  );
  late final List<R9DraftSubtask> _initialSubtasks = [
    for (final s in decodeTemplateSubtasks(widget.template?.subtasksJson))
      R9DraftSubtask(
        title: s.title,
        priority: s.priority,
        effortMinutes: s.effortMinutes,
      ),
  ];

  late final TextEditingController _title = TextEditingController(
    text: _initialTitle,
  );
  late final TextEditingController _notes = TextEditingController(
    text: _initialNotes,
  );
  late final TextEditingController _tagInput = TextEditingController();
  late int _priority = _initialPriority;
  late int? _effortMinutes = _initialEffortMinutes;
  late int? _calendarId = _initialCalendarId;
  late List<String> _tagNames = [..._initialTagNames];
  late List<R9DraftSubtask> _subtasks = [..._initialSubtasks];
  String? _tagError;
  String? _error;
  bool _saving = false;
  bool _lastDirty = false;

  @override
  void initState() {
    super.initState();
    _title.addListener(_onTextChanged);
    _notes.addListener(_onTextChanged);
    _tagInput.addListener(_onTextChanged);
  }

  void _onTextChanged() {
    final dirty = _isDirty;
    if (dirty == _lastDirty) return;
    _lastDirty = dirty;
    if (mounted) setState(() {});
  }

  bool get _isDirty {
    if (_title.text.trim() != _initialTitle.trim()) return true;
    if (_notes.text.trim() != _initialNotes.trim()) return true;
    if (_tagInput.text.trim().isNotEmpty) return true;
    if (_priority != _initialPriority) return true;
    if (normalizeEffortMinutes(_effortMinutes) != _initialEffortMinutes) {
      return true;
    }
    if (_calendarId != _initialCalendarId) return true;
    if (!listEquals(_tagNames, _initialTagNames)) return true;
    if (!_sameSubtasks(_subtasks, _initialSubtasks)) return true;
    return false;
  }

  static bool _sameSubtasks(
    List<R9DraftSubtask> a,
    List<R9DraftSubtask> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].title.trim() != b[i].title.trim() ||
          a[i].priority != b[i].priority ||
          normalizeEffortMinutes(a[i].effortMinutes) !=
              normalizeEffortMinutes(b[i].effortMinutes)) {
        return false;
      }
    }
    return true;
  }

  Future<void> _requestClose() async {
    if (_saving) return;
    if (!_isDirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final discard = await confirmR9EditorDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _title.removeListener(_onTextChanged);
    _notes.removeListener(_onTextChanged);
    _tagInput.removeListener(_onTextChanged);
    _title.dispose();
    _notes.dispose();
    _tagInput.dispose();
    super.dispose();
  }

  void _addTagName(String raw) {
    final l = R9EditorStrings.of(context);
    final name = raw.trim();
    if (name.isEmpty) return;
    if (_tagNames.contains(name)) {
      setState(() => _tagError = l.templateTagDuplicate);
      return;
    }
    setState(() {
      _tagNames = [..._tagNames, name]..sort();
      _tagError = null;
      _tagInput.clear();
    });
  }

  Future<void> _pickEffort() async {
    final picked = await showR9EffortPicker(context, initial: _effortMinutes);
    if (picked == null || !mounted) return;
    setState(() => _effortMinutes = picked == 0 ? null : picked);
  }

  Future<void> _pickCalendar() async {
    final picked = await showR9CalendarPicker(
      context,
      ref,
      selected: _calendarId,
    );
    if (picked == null || !mounted) return;
    setState(() => _calendarId = picked);
  }

  Future<void> _editSubtasks() async {
    final result = await showR9DraftSubtaskSheet(context, initial: _subtasks);
    if (result == null || !mounted) return;
    setState(() => _subtasks = result);
  }

  Future<void> _save() async {
    if (_saving) return;
    final l = R9EditorStrings.of(context);
    final title = _title.text.trim();
    if (title.isEmpty) {
      setState(() => _error = l.templateNameRequired);
      return;
    }
    if (title.length > 200) {
      setState(() => _error = l.templateNameTooLong);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final notes = _notes.text.trim();
    final subtasks = [
      for (final s in _subtasks)
        if (s.title.trim().isNotEmpty)
          TodoTemplateSubtask(
            title: s.title.trim(),
            priority: s.priority,
            effortMinutes: normalizeEffortMinutes(s.effortMinutes),
          ),
    ];
    try {
      final existing = widget.template;
      if (existing == null) {
        await ref.read(createTodoTemplateProvider)(
          title: title,
          notes: notes.isEmpty ? null : notes,
          priority: _priority,
          effortMinutes: normalizeEffortMinutes(_effortMinutes),
          calendarId: _calendarId,
          tagNames: _tagNames,
          subtasks: subtasks,
        );
      } else {
        await ref.read(updateTodoTemplateProvider)(
          existing.id,
          title: title,
          notes: notes.isEmpty ? null : notes,
          priority: _priority,
          effortMinutes: normalizeEffortMinutes(_effortMinutes),
          calendarId: _calendarId,
          tagNames: _tagNames,
          subtasks: subtasks,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(title);
    } catch (error) {
      debugPrint('r9: template save failed: $error');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = l.templateSaveFailed;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final calendars = ref.watch(r9CalendarsProvider);
    final existingTags = ref.watch(r9TagsProvider);
    final calendarName =
        _calendarId != null && calendars.containsKey(_calendarId)
        ? calendars[_calendarId]!.name
        : l.templateCalendarDefault;
    final addableTags = [
      for (final tag in existingTags)
        if (!_tagNames.contains(tag.name)) tag.name,
    ];

    final isDirty = _isDirty;
    _lastDirty = isDirty;
    return PopScope(
      canPop: !_saving && !isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_saving) _requestClose();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHead(
            title: widget.template == null
                ? l.templateNewTitle
                : l.templateEditTitle,
            onClose: _requestClose,
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _LabeledField(
                  label: l.templateNameLabel,
                  controller: _title,
                  hint: l.templateNameHint,
                  autofocus: widget.template == null,
                ),
                const SizedBox(height: 12),
                _LabeledField(
                  label: l.notes,
                  controller: _notes,
                  hint: l.notesHint,
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
                Text(
                  l.priority,
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 11.5,
                    color: ds.muted,
                  ),
                ),
                const SizedBox(height: 6),
                R9Segmented<int>(
                  value: _priority,
                  expanded: true,
                  onChanged: (value) => setState(() => _priority = value),
                  options: [
                    R9SegmentedOption(0, l.priorityNone),
                    R9SegmentedOption(1, l.priorityLow),
                    R9SegmentedOption(2, l.priorityMedium),
                    R9SegmentedOption(3, l.priorityHigh),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  decoration: BoxDecoration(
                    color: ds.surface,
                    borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                    border: Border.all(color: ds.line),
                  ),
                  child: Column(
                    children: [
                      R9Field(
                        label: l.effortTitle,
                        value: l.effortText(_effortMinutes),
                        icon: Icons.schedule,
                        onTap: _pickEffort,
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 14,
                          color: ds.faint,
                        ),
                      ),
                      Divider(height: 1, color: ds.lineSoft),
                      R9Field(
                        label: l.calendar,
                        value: calendarName,
                        icon: Icons.folder_outlined,
                        onTap: _pickCalendar,
                        trailing: _calendarId == null
                            ? Icon(
                                Icons.chevron_right,
                                size: 14,
                                color: ds.faint,
                              )
                            : R9IconButton(
                                icon: Icons.close,
                                iconSize: 14,
                                tooltip: l.templateCalendarDefault,
                                onPressed: () =>
                                    setState(() => _calendarId = null),
                              ),
                      ),
                      Divider(height: 1, color: ds.lineSoft),
                      R9Field(
                        label: l.templateSubtaskSheetTitle,
                        value: _subtasks.isEmpty
                            ? l.templateSubtaskEmptyHint
                            : l.templateSubtaskCount(_subtasks.length),
                        icon: Icons.checklist,
                        onTap: _editSubtasks,
                        mutedValue: _subtasks.isEmpty,
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 14,
                          color: ds.faint,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_subtasks.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  for (final s in _subtasks)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        '· ${s.title.trim()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: R9Type.meta.copyWith(color: ds.ink2),
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Text(
                  l.templateSubtasksHint,
                  style: R9Type.micro.copyWith(fontSize: 11.5, color: ds.muted),
                ),
                const SizedBox(height: 12),
                Text(
                  l.tags,
                  style: R9Type.fieldLabel.copyWith(
                    fontSize: 11.5,
                    color: ds.muted,
                  ),
                ),
                const SizedBox(height: 6),
                if (_tagNames.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in _tagNames)
                        R9Chip(
                          label: name,
                          onRemove: () => setState(
                            () => _tagNames = [
                              for (final t in _tagNames)
                                if (t != name) t,
                            ],
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                Row(
                  children: [
                    Expanded(
                      child: _LabeledField(
                        label: l.tags,
                        controller: _tagInput,
                        hint: l.templateTagsHint,
                        onSubmitted: (_) => _addTagName(_tagInput.text),
                      ),
                    ),
                    const SizedBox(width: 8),
                    R9Button(
                      label: l.templateTagAdd,
                      small: true,
                      onPressed: () => _addTagName(_tagInput.text),
                    ),
                  ],
                ),
                if (_tagError != null) ...[
                  const SizedBox(height: 6),
                  Text(_tagError!, style: R9Type.meta.copyWith(color: ds.warn)),
                ],
                if (addableTags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final name in addableTags)
                        R9Chip(
                          label: name,
                          icon: Icons.add,
                          onTap: () => _addTagName(name),
                        ),
                    ],
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: R9Type.meta.copyWith(color: ds.danger)),
                ],
              ],
            ),
          ),
        ),
        _SheetFooter(
          children: [
            R9Button(
              label: l.cancel,
              variant: R9ButtonVariant.ghost,
              onPressed: _saving ? null : _requestClose,
            ),
            R9Button(
              label: _saving ? l.saving : l.save,
              variant: R9ButtonVariant.primary,
              onPressed: _saving ? null : _save,
            ),
          ],
        ),
      ],
      ),
    );
  }
}

/// Shared subtask editor used by both the composer and the template editor.
/// Returns the edited subtasks (blank titles dropped) or null when cancelled.
Future<List<R9DraftSubtask>?> showR9DraftSubtaskSheet(
  BuildContext context, {
  required List<R9DraftSubtask> initial,
}) {
  return showR9Sheet<List<R9DraftSubtask>>(
    context,
    desktopDialog: true,
    enableDrag: false,
    builder: (_) => _SubtaskEditorSheet(initial: initial),
  );
}

class _SubtaskRowState {
  _SubtaskRowState(R9DraftSubtask source)
    : controller = TextEditingController(text: source.title),
      priority = source.priority,
      effortMinutes = source.effortMinutes;

  final TextEditingController controller;
  int priority;
  int? effortMinutes;
}

class _SubtaskEditorSheet extends StatefulWidget {
  const _SubtaskEditorSheet({required this.initial});

  final List<R9DraftSubtask> initial;

  @override
  State<_SubtaskEditorSheet> createState() => _SubtaskEditorSheetState();
}

class _SubtaskEditorSheetState extends State<_SubtaskEditorSheet> {
  late final List<_SubtaskRowState> _rows = [
    for (final s in widget.initial) _SubtaskRowState(s),
  ];
  bool _lastDirty = false;

  @override
  void initState() {
    super.initState();
    for (final row in _rows) {
      row.controller.addListener(_onRowChanged);
    }
  }

  void _onRowChanged() {
    final dirty = _isDirty;
    if (dirty == _lastDirty) return;
    _lastDirty = dirty;
    if (mounted) setState(() {});
  }

  bool get _isDirty {
    if (_rows.length != widget.initial.length) return true;
    for (var i = 0; i < _rows.length; i++) {
      final row = _rows[i];
      final initial = widget.initial[i];
      if (row.controller.text.trim() != initial.title.trim() ||
          row.priority != initial.priority ||
          normalizeEffortMinutes(row.effortMinutes) !=
              normalizeEffortMinutes(initial.effortMinutes)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _requestClose() async {
    if (!_isDirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final discard = await confirmR9EditorDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    for (final row in _rows) {
      row.controller.removeListener(_onRowChanged);
      row.controller.dispose();
    }
    super.dispose();
  }

  void _addRow() {
    final row = _SubtaskRowState(const R9DraftSubtask(title: ''));
    row.controller.addListener(_onRowChanged);
    setState(() => _rows.add(row));
  }

  void _removeRow(_SubtaskRowState row) {
    row.controller.removeListener(_onRowChanged);
    setState(() => _rows.remove(row));
    row.controller.dispose();
  }

  Future<void> _pickEffort(_SubtaskRowState row) async {
    final picked = await showR9EffortPicker(
      context,
      initial: row.effortMinutes,
    );
    if (picked == null || !mounted) return;
    setState(() => row.effortMinutes = picked == 0 ? null : picked);
  }

  void _done() {
    Navigator.of(context).pop([
      for (final row in _rows)
        if (row.controller.text.trim().isNotEmpty)
          R9DraftSubtask(
            title: row.controller.text.trim(),
            priority: row.priority,
            effortMinutes: normalizeEffortMinutes(row.effortMinutes),
          ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final l = R9EditorStrings.of(context);
    final isDirty = _isDirty;
    _lastDirty = isDirty;
    return PopScope(
      canPop: !isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHead(
            title: l.templateSubtaskSheetTitle,
            onClose: _requestClose,
          ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      l.templateSubtaskEmptyHint,
                      style: R9Type.meta.copyWith(color: ds.muted),
                    ),
                  ),
                for (final row in _rows)
                  Padding(
                    key: ObjectKey(row),
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(10, 4, 4, 8),
                      decoration: BoxDecoration(
                        color: ds.surface,
                        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
                        border: Border.all(color: ds.line),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: row.controller,
                                  style: R9Type.fieldValue.copyWith(
                                    fontSize: 13.5,
                                    color: ds.ink,
                                  ),
                                  decoration: InputDecoration(
                                    isCollapsed: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 9,
                                    ),
                                    hintText: l.subtaskHint,
                                    hintStyle: R9Type.fieldValue.copyWith(
                                      fontSize: 13.5,
                                      color: ds.faint,
                                    ),
                                    border: InputBorder.none,
                                  ),
                                ),
                              ),
                              R9IconButton(
                                icon: Icons.delete_outline,
                                iconSize: 16,
                                tooltip: l.removeSubtask,
                                onPressed: () => _removeRow(row),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              R9Chip(
                                label: r9TemplatePriorityLabel(l, row.priority),
                                icon: R9Icons.priority,
                                onTap: () => setState(
                                  () => row.priority = (row.priority + 1) % 4,
                                ),
                              ),
                              R9Chip(
                                label: l.effortText(row.effortMinutes),
                                icon: Icons.schedule,
                                onTap: () => _pickEffort(row),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: R9Button(
                    label: l.addSubtask,
                    icon: Icons.add,
                    small: true,
                    onPressed: _addRow,
                  ),
                ),
              ],
            ),
          ),
        ),
        _SheetFooter(
          children: [
            R9Button(
              label: l.cancel,
              variant: R9ButtonVariant.ghost,
              onPressed: _requestClose,
            ),
            R9Button(
              label: l.done,
              variant: R9ButtonVariant.primary,
              onPressed: _done,
            ),
          ],
        ),
      ],
      ),
    );
  }
}

class _SheetHead extends StatelessWidget {
  const _SheetHead({required this.title, required this.onClose});

  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: R9Type.sheetTitle.copyWith(color: ds.ink),
            ),
          ),
          R9IconButton(
            icon: Icons.close,
            iconSize: 16,
            tooltip: R9EditorStrings.of(context).close,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _SheetFooter extends StatelessWidget {
  const _SheetFooter({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: children,
      ),
    );
  }
}

class _LabeledField extends StatelessWidget {
  const _LabeledField({
    required this.label,
    required this.controller,
    this.hint,
    this.autofocus = false,
    this.minLines = 1,
    this.maxLines = 1,
    this.onSubmitted,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final bool autofocus;
  final int minLines;
  final int maxLines;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: R9Type.fieldLabel.copyWith(fontSize: 11.5, color: ds.muted),
        ),
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: ds.surface,
            borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
            border: Border.all(color: ds.line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            minLines: minLines,
            maxLines: maxLines,
            style: R9Type.fieldValue.copyWith(fontSize: 13.5, color: ds.ink),
            decoration: InputDecoration(
              isCollapsed: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 9),
              hintText: hint,
              hintStyle: R9Type.fieldValue.copyWith(
                fontSize: 13.5,
                color: ds.faint,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onSubmitted: onSubmitted,
          ),
        ),
      ],
    );
  }
}
