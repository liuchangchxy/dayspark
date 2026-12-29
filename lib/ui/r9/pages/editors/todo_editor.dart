part of '../editors.dart';

class _TodoEditorSheet extends ConsumerStatefulWidget {
  const _TodoEditorSheet({required this.todo, this.occurrenceId});

  final Todo todo;
  final String? occurrenceId;

  @override
  ConsumerState<_TodoEditorSheet> createState() => _TodoEditorSheetState();
}

class _TodoEditorSheetState extends ConsumerState<_TodoEditorSheet> {
  late final TextEditingController _title;
  late final TextEditingController _notes;
  late int _calendarId;
  late String _spaceSlug;
  late int _priority;
  late int? _effortMinutes;
  // R9.1 §53: the AI autonomy judgement and its optional one-line reason.
  // Null means "not judged"; the two chips toggle either value on and off.
  String? _aiAutonomy;
  late final TextEditingController _aiAutonomyReason;
  late String _status;
  late DateTime? _due;
  late bool _dueHasTime;
  late R9RepeatDraft _repeat;
  late final R9RepeatDraft _initialRepeat;
  late bool _unknownLegacy;

  Set<int> _tagIds = {};
  Set<int> _initialTagIds = {};
  List<R9ReminderDraft> _reminders = [];
  List<Reminder> _initialReminders = [];
  List<R9AttachmentDraft> _attachments = [];
  List<Attachment> _initialAttachments = [];

  bool _loading = true;
  bool _saving = false;
  bool _aiBusy = false;
  bool _lastDirty = false;
  bool _hasActiveParent = false;
  bool _hasActiveChildren = false;
  String? _loadError;

  Todo get _todo => widget.todo;

  @override
  void initState() {
    super.initState();
    final todo = widget.todo;
    _title = TextEditingController(text: todo.summary);
    _notes = TextEditingController(text: todo.description ?? '');
    _calendarId = todo.calendarId;
    _spaceSlug = todo.spaceId ?? personalSpaceSlug;
    _priority = todo.priority;
    _effortMinutes = normalizeEffortMinutes(todo.effortMinutes);
    _aiAutonomy = normalizeAiAutonomyRead(todo.aiAutonomy);
    _aiAutonomyReason = TextEditingController(
      text: _aiAutonomy == null
          ? ''
          : normalizeAiAutonomyReasonRead(todo.aiAutonomyReason) ?? '',
    );
    _status = todo.status;
    _due = todo.dueDate;
    _dueHasTime = dueHasClock(todo.dueDate, explicit: todo.dueHasTime);
    _unknownLegacy = _detectUnknownLegacy(todo);
    _repeat = R9RepeatDraft.fromRule(
      todo.rrule ?? todo.recurrenceRule,
      fallbackStart: todo.dueDate ?? todo.startDate,
    );
    _initialRepeat = _repeat;
    _title.addListener(_onTextChanged);
    _notes.addListener(_onTextChanged);
    _aiAutonomyReason.addListener(_onTextChanged);
    _loadAssociations();
  }

  void _onTextChanged() {
    final dirty = _isDirty;
    if (dirty == _lastDirty) return;
    _lastDirty = dirty;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _title.removeListener(_onTextChanged);
    _notes.removeListener(_onTextChanged);
    _aiAutonomyReason.removeListener(_onTextChanged);
    _title.dispose();
    _notes.dispose();
    _aiAutonomyReason.dispose();
    super.dispose();
  }

  bool _detectUnknownLegacy(Todo todo) {
    try {
      return TodoRecurrence.fromTodo(todo).isUnknownLegacy;
    } catch (_) {
      return todo.rrule != null;
    }
  }

  Future<void> _loadAssociations() async {
    try {
      final tags = await ref.read(todoTagsProvider(_todo.id).future);
      final reminders = await ref.read(todoRemindersProvider(_todo.id).future);
      final attachments = await ref.read(
        todoAttachmentsProvider(_todo.id).future,
      );
      final db = ref.read(databaseProvider);
      final activeParent = _todo.parentId == null
          ? null
          : await (db.select(db.todos)
                  ..where((row) => row.id.equals(_todo.parentId!))
                  ..where((row) => row.deletedAt.isNull()))
                .getSingleOrNull();
      final activeChild =
          await (db.select(db.todos)
                ..where((row) => row.parentId.equals(_todo.id))
                ..where((row) => row.deletedAt.isNull())
                ..limit(1))
              .getSingleOrNull();
      if (!mounted) return;
      setState(() {
        _tagIds = {for (final tag in tags) tag.id};
        _initialTagIds = {..._tagIds};
        _reminders = [
          for (final row in reminders)
            R9ReminderDraft(id: row.id, triggerTime: row.triggerTime),
        ];
        _initialReminders = reminders;
        _attachments = [
          for (final row in attachments) R9AttachmentDraft.fromRow(row),
        ];
        _initialAttachments = attachments;
        _hasActiveParent = activeParent != null;
        _hasActiveChildren = activeChild != null;
        _loading = false;
        _loadError = null;
      });
    } catch (error) {
      debugPrint('r9 todo editor: association load failed: $error');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = R9EditorStrings.of(context).associationsFailed;
      });
    }
  }

  void _retryAssociations() {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    _loadAssociations();
  }

  bool get _ruleDateOnly {
    final start = _todo.startDate;
    if (start != null) return start.hour == 0 && start.minute == 0;
    return !_dueHasTime;
  }

  DateTime? get _ruleAnchor => _todo.startDate ?? _due;

  bool get _hasRule => !_repeat.isNone || _repeat.isUnsupported;

  bool get _repeatLocked => _unknownLegacy || _repeat.isUnsupported;

  RecurrenceSpec? _existingSpec(Todo todo) {
    try {
      return TodoRecurrence.fromTodo(todo).spec;
    } catch (_) {
      return null;
    }
  }

  String? get _previewRule {
    if (_unknownLegacy || _repeat.isUnsupported) {
      return _todo.recurrenceRule ?? _todo.rrule;
    }
    final anchor = _ruleAnchor;
    if (anchor == null) return _repeat.isNone ? null : _todo.rrule;
    return _repeat.toRrule(
      valueType: _ruleDateOnly
          ? RecurrenceValueType.date
          : RecurrenceValueType.dateTime,
      anchor: anchor,
    );
  }

  RecurrenceSpec? _buildSpec(R9EditorStrings l, {bool preserveRule = false}) {
    if (_unknownLegacy) return null;
    final existing = _existingSpec(_todo);
    if (_repeat.isUnsupported && existing == null) return null;
    if (_repeat.isNone && !_repeat.isUnsupported) return null;
    final start = _todo.startDate;
    final anchor = start ?? _due;
    if (anchor == null) {
      _showSnack(context, l.recurrenceNeedsDate);
      return null;
    }
    final dateOnly = _ruleDateOnly;
    final local = anchor.toLocal();
    final value = dateOnly
        ? LocalDate(local.year, local.month, local.day)
        : LocalDateTime(
            local.year,
            local.month,
            local.day,
            local.hour,
            local.minute,
            0,
          );
    // An untouched rule is written back verbatim. Rebuilding it from the
    // editor's limited vocabulary would rewrite a specific UNTIL into local
    // midnight and drop valid parts the editor never offered.
    final raw = preserveRule
        ? (_todo.recurrenceRule ?? _todo.rrule)
        : _repeat.isUnsupported
        ? existing!.rule.canonical
        : _repeat.toRrule(
            valueType: dateOnly
                ? RecurrenceValueType.date
                : RecurrenceValueType.dateTime,
            anchor: anchor,
          );
    if (raw == null) return null;
    return RecurrenceSpec.parse(
      anchor: RecurrenceAnchor(
        source: start != null
            ? RecurrenceAnchorSource.start
            : RecurrenceAnchorSource.due,
        value: value,
      ),
      timeZone: _recurrenceZone(_todo),
      rrule: raw,
    );
  }

  String _recurrenceZone(Todo todo) {
    try {
      final spec = TodoRecurrence.fromTodo(todo).spec;
      if (spec != null) return spec.timeZone;
    } catch (_) {
      // A malformed legacy row falls back to the device zone below.
    }
    ensureTodoRecurrenceTimeZonesInitialized();
    return tz.local.name;
  }

  @override
  Widget build(BuildContext context) {
    final l = R9EditorStrings.of(context);
    final desktop =
        MediaQuery.sizeOf(context).width >= R9Size.desktopBreakpoint;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _loadError != null
        ? _EditorError(
            message: _loadError!,
            retryLabel: l.retry,
            onRetry: _retryAssociations,
          )
        : _buildForm(context, l, desktop: desktop);
    final aiEnabled =
        ref
            .watch(featureFlagsProvider)
            .valueOrNull
            ?.isEnabled(FeatureFlag.aiAssistant) ??
        false;
    final hasAi = aiEnabled && ref.watch(aiConfigProvider).valueOrNull != null;
    final isDirty = _isDirty;
    _lastDirty = isDirty;
    return PopScope(
      canPop: !isDirty && !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: _EditorShell(
        title: l.editorTodoTitle,
        onClose: _requestClose,
        desktop: desktop,
        actions: [
          if (hasAi)
            _aiBusy
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : R9IconButton(
                    icon: Icons.auto_awesome,
                    size: R9Size.touchTarget,
                    iconSize: 16,
                    tooltip: l.aiParse,
                    onPressed: (_saving || _loading) ? null : _aiParse,
                  ),
        ],
        footer: _EditorFooter(
          saving: _saving || _loading,
          onCancel: _requestClose,
          onSave: _save,
          cancelLabel: l.cancel,
          saveLabel: l.save,
          savingLabel: l.saving,
        ),
        child: body,
      ),
    );
  }

  bool get _isDirty {
    if (_title.text.trim() != _todo.summary.trim()) return true;
    if (_notes.text.trim() != (_todo.description ?? '').trim()) return true;
    if (_calendarId != _todo.calendarId) return true;
    if (_spaceSlug != (_todo.spaceId ?? personalSpaceSlug)) return true;
    if (_priority != _todo.priority) return true;
    if (_effortMinutes != normalizeEffortMinutes(_todo.effortMinutes)) {
      return true;
    }
    if (_aiAutonomy != normalizeAiAutonomyRead(_todo.aiAutonomy)) return true;
    if (_autonomyReasonForSave() !=
        (_aiAutonomy == null
            ? null
            : normalizeAiAutonomyReasonRead(_todo.aiAutonomyReason))) {
      return true;
    }
    if (_status != _todo.status) return true;
    if (_dueHasTime != dueHasClock(_todo.dueDate, explicit: _todo.dueHasTime)) {
      return true;
    }
    if (_due?.millisecondsSinceEpoch != _todo.dueDate?.millisecondsSinceEpoch) {
      return true;
    }
    if (!_unknownLegacy && !_sameRepeat(_initialRepeat, _repeat)) return true;
    if (!setEquals(_tagIds, _initialTagIds)) return true;
    if (_reminders.length != _initialReminders.length) return true;
    final initialReminders = {
      for (final row in _initialReminders)
        row.id: row.triggerTime.millisecondsSinceEpoch,
    };
    for (final draft in _reminders) {
      final id = draft.id;
      if (id == null) return true;
      if (initialReminders[id] != draft.triggerTime.millisecondsSinceEpoch) {
        return true;
      }
    }
    if (_attachments.length != _initialAttachments.length) return true;
    final initialAttachments = {for (final row in _initialAttachments) row.id};
    for (final draft in _attachments) {
      if (draft.id == null || !initialAttachments.contains(draft.id)) {
        return true;
      }
    }
    return false;
  }

  static bool _sameRepeat(R9RepeatDraft a, R9RepeatDraft b) =>
      a.frequency == b.frequency &&
      a.interval == b.interval &&
      setEquals(a.weekdays, b.weekdays) &&
      a.endMode == b.endMode &&
      a.until?.millisecondsSinceEpoch == b.until?.millisecondsSinceEpoch &&
      a.count == b.count &&
      a.unsupportedRule == b.unsupportedRule &&
      a.explicitWeekdays == b.explicitWeekdays &&
      a.skipWeekend == b.skipWeekend &&
      a.skipHoliday == b.skipHoliday &&
      a.nthOrdinal == b.nthOrdinal &&
      a.nthWeekday == b.nthWeekday;

  Future<void> _requestClose() async {
    if (_saving) return;
    if (!_isDirty) {
      if (mounted) Navigator.of(context).pop();
      return;
    }
    final discard = await confirmR9EditorDiscard(context);
    if (discard && mounted) Navigator.of(context).pop();
  }

  Future<void> _pickEffort() async {
    final picked = await showR9EffortPicker(context, initial: _effortMinutes);
    if (picked == null || !mounted) return;
    setState(() => _effortMinutes = normalizeEffortMinutes(picked));
  }

  /// The reason as it is written: trimmed, empty reads as null, and a no
  /// judgement never carries a reason (`R9.1 §53`).
  String? _autonomyReasonForSave() {
    if (_aiAutonomy == null) return null;
    final trimmed = _aiAutonomyReason.text.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Selecting the active chip again clears the judgement (and its reason).
  void _toggleAutonomy(String? value) {
    setState(() {
      if (_aiAutonomy == value) {
        _aiAutonomy = null;
        _aiAutonomyReason.clear();
      } else {
        _aiAutonomy = value;
      }
    });
  }

  Future<void> _aiParse() async {
    if (_aiBusy || _saving || _loading) return;
    final l = R9EditorStrings.of(context);
    final aiEnabled =
        ref
            .read(featureFlagsProvider)
            .valueOrNull
            ?.isEnabled(FeatureFlag.aiAssistant) ??
        false;
    if (!aiEnabled) return;
    final text = _title.text.trim();
    if (text.isEmpty) {
      _showSnack(context, l.aiParseNeedsTitle);
      return;
    }
    final config = ref.read(aiConfigProvider).valueOrNull;
    if (config == null) {
      _showSnack(context, l.aiParseNeedsConfig);
      return;
    }
    setState(() => _aiBusy = true);
    try {
      final result = await ref.read(parseNaturalLanguageProvider)(
        config: config,
        input: text,
        type: 'todo',
      );
      if (!mounted) return;
      final filled = <String>[];
      setState(() {
        final rawDue = result['due_date'];
        if (rawDue is String && _due == null) {
          final parsed = DateTime.tryParse(rawDue);
          if (parsed != null) {
            _due = parsed;
            _dueHasTime = parsed.hour != 0 || parsed.minute != 0;
            filled.add(l.due);
          }
        }
        final priority = result['priority'];
        if (priority is int && _priority == 0) {
          _priority = priority.clamp(0, 3);
          filled.add(l.priority);
        }
        final description = result['description'];
        if (description is String &&
            description.trim().isNotEmpty &&
            _notes.text.trim().isEmpty) {
          _notes.text = description.trim();
          filled.add(l.notes);
        }
      });
      if (!mounted) return;
      _showSnack(
        context,
        filled.isEmpty
            ? l.aiNothingFilled
            : l.aiFilledFields(filled.join(l.zh ? '、' : ', ')),
      );
    } catch (error) {
      debugPrint('r9 todo editor: ai parse failed: $error');
      if (mounted) _showSnack(context, l.aiParseFailed);
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  Widget _buildForm(
    BuildContext context,
    R9EditorStrings l, {
    required bool desktop,
  }) {
    final ds = context.r9;
    final tags = ref.watch(r9TagsProvider);
    final tagById = {for (final tag in tags) tag.id: tag};
    final selectedTags = [
      for (final id in _tagIds)
        if (tagById[id] != null) tagById[id]!,
    ];
    final anchor = _due != null && _dueHasTime ? _due : null;
    final spaces =
        ref.watch(spacesProvider).valueOrNull ?? const <SpaceRecord>[];
    final spaceLabel = _spaceLabelFor(l, spaces, _spaceSlug);
    final spaceLockReason = _spaceLockReason(l, listen: true);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _EditorInput(
            label: l.titleLabel,
            controller: _title,
            hint: l.titleHintTodo,
            style: R9Type.sectionTitle.copyWith(fontSize: 19),
            maxLines: 2,
            autofocus: desktop,
          ),
          const SizedBox(height: 10),
          _EditorSection(
            title: l.statusSection,
            children: [
              const SizedBox(height: 4),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: R9Segmented<String>(
                  value: _status,
                  onChanged: (value) => setState(() => _status = value),
                  options: [
                    R9SegmentedOption('NEEDS-ACTION', l.statusNeedsAction),
                    R9SegmentedOption('IN-PROCESS', l.statusInProcess),
                    R9SegmentedOption('COMPLETED', l.statusCompleted),
                    R9SegmentedOption('CANCELLED', l.statusCancelled),
                  ],
                ),
              ),
            ],
          ),
          if (_unknownLegacy) _EditorNote(l.legacyRecurrenceLocked),
          _EditorSection(
            title: l.timeSection,
            children: [
              _EditorField(
                label: l.dueDate,
                value: _due == null
                    ? l.noDue
                    : '${l.monthDay(_due!)} ${l.weekday(_due!)}',
                icon: R9Icons.deadline,
                mutedValue: _due == null,
                onTap: _unknownLegacy ? null : _pickDueDate,
              ),
              if (_due != null)
                _EditorField(
                  label: l.dueTime,
                  value: _dueHasTime ? l.clock(_due!) : l.dateOnly,
                  icon: R9Icons.deadline,
                  onTap: _unknownLegacy ? null : _pickDueTime,
                ),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: R9Segmented<bool>(
                  value: _dueHasTime,
                  onChanged: _unknownLegacy ? (_) {} : _setDueHasTime,
                  options: [
                    R9SegmentedOption(false, l.dateOnly),
                    R9SegmentedOption(true, l.withTime),
                  ],
                ),
              ),
              if (_due != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: R9Button(
                    label: l.clear,
                    variant: R9ButtonVariant.ghost,
                    onPressed: _unknownLegacy
                        ? null
                        : () => setState(() {
                            _due = null;
                            _dueHasTime = false;
                          }),
                  ),
                ),
              _EditorField(
                label: l.repeat,
                value: _previewRule == null
                    ? l.repeatNever
                    : l.repeatSummary(_previewRule),
                icon: R9Icons.repeat,
                onTap: _repeatLocked ? _explainLockedRepeat : _pickRepeat,
              ),
              _EditorField(
                label: l.reminders,
                value: _reminders.isEmpty
                    ? l.noReminders
                    : l.reminderCount(_reminders.length),
                icon: R9Icons.reminder,
                mutedValue: _reminders.isEmpty,
                onTap: () => _pickReminders(anchor),
              ),
            ],
          ),
          _EditorSection(
            title: l.organizer,
            children: [
              spaceLockReason != null
                  ? R9Field(
                      label: l.space,
                      value: spaceLabel,
                      icon: Icons.workspaces_outline,
                      mutedValue: true,
                      trailing: Icon(
                        Icons.lock_outline,
                        size: 13,
                        color: ds.faint,
                      ),
                      onTap: () => _showSnack(context, spaceLockReason),
                    )
                  : _EditorField(
                      label: l.space,
                      value: spaceLabel,
                      icon: Icons.workspaces_outline,
                      onTap: _pickSpace,
                    ),
              if (spaceLockReason != null) _EditorNote(spaceLockReason),
              const SizedBox(height: 8),
              _EditorField(
                label: l.calendar,
                value:
                    ref.watch(r9CalendarsProvider)[_calendarId]?.name ??
                    l.calendar,
                icon: Icons.folder_outlined,
                onTap: _pickCalendar,
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: R9Segmented<int>(
                  value: _priority,
                  onChanged: (value) => setState(() => _priority = value),
                  options: [
                    R9SegmentedOption(0, l.priorityNone),
                    R9SegmentedOption(
                      1,
                      l.priorityLow,
                      tone: (c) => r9PriorityTone(c, 1),
                    ),
                    R9SegmentedOption(
                      2,
                      l.priorityMedium,
                      tone: (c) => r9PriorityTone(c, 2),
                    ),
                    R9SegmentedOption(
                      3,
                      l.priorityHigh,
                      tone: (c) => r9PriorityTone(c, 3),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              _EditorField(
                label: l.effort,
                value: l.effortText(_effortMinutes),
                icon: Icons.hourglass_empty,
                mutedValue: _effortMinutes == null,
                onTap: _pickEffort,
              ),
              const SizedBox(height: 14),
              Text(
                l.autonomySection,
                style: R9Type.fieldValue.copyWith(color: ds.ink2),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  R9Chip(
                    key: const ValueKey('autonomy:autonomous'),
                    label: l.autonomyAutonomous,
                    selected: _aiAutonomy == aiAutonomyAutonomous,
                    onTap: () => _toggleAutonomy(aiAutonomyAutonomous),
                  ),
                  R9Chip(
                    key: const ValueKey('autonomy:human_required'),
                    label: l.autonomyHumanRequired,
                    selected: _aiAutonomy == aiAutonomyHumanRequired,
                    onTap: () => _toggleAutonomy(aiAutonomyHumanRequired),
                  ),
                ],
              ),
              if (_aiAutonomy != null)
                _AutonomyReasonInput(
                  key: const ValueKey('autonomy:reason'),
                  label: l.autonomyReason,
                  controller: _aiAutonomyReason,
                  hint: l.autonomyReasonHint,
                  maxLength: aiAutonomyReasonMaxLength,
                ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    l.tags,
                    style: R9Type.fieldValue.copyWith(color: ds.ink2),
                  ),
                  const Spacer(),
                  R9Button(label: l.add, small: true, onPressed: _pickTags),
                ],
              ),
              const SizedBox(height: 8),
              if (selectedTags.isEmpty)
                _EmptyHint(l.noTags)
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in selectedTags)
                      R9Chip(
                        label: tag.name,
                        leading: R9Dot(
                          color: r9ColorFromHex(tag.color),
                          size: 6,
                        ),
                        onRemove: () => setState(() => _tagIds.remove(tag.id)),
                      ),
                  ],
                ),
            ],
          ),
          _EditorSection(
            title: l.content,
            children: [
              _EditorInput(
                label: l.notes,
                controller: _notes,
                hint: l.notesHint,
                style: R9Type.body,
                minLines: 2,
                maxLines: 6,
              ),
            ],
          ),
          _EditorSection(
            title: l.attachments,
            action: R9Button(
              label: l.add,
              small: true,
              onPressed: _addAttachment,
            ),
            children: [
              const SizedBox(height: 4),
              _attachmentRows(
                context,
                ref,
                l,
                _attachments,
                onRemove: (draft) => setState(() => _attachments.remove(draft)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            l.metaLine(
              l.dateAndClock(_todo.createdAt),
              l.dateAndClock(_todo.updatedAt),
            ),
            style: R9Type.micro.copyWith(color: ds.faint),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _pickDueDate() async {
    // The product's own due picker (month grid + date-only/with-time), not a
    // Material DatePicker followed by a second dialog (SPEC §12.4).
    final now = DateTime.now();
    final value = await showR9DuePicker(
      context,
      initial: R9DueValue(_due, _dueHasTime),
      base: DateTime(now.year, now.month, now.day),
    );
    if (value == null || !mounted) return;
    setState(() {
      final date = value.date;
      if (date == null) {
        _due = null;
        _dueHasTime = false;
        return;
      }
      _due = value.hasTime
          ? DateTime(
              date.year,
              date.month,
              date.day,
              _due?.hour ?? 9,
              _due?.minute ?? 0,
            )
          : DateTime(date.year, date.month, date.day);
      _dueHasTime = value.hasTime;
    });
  }

  Future<void> _pickDueTime() async {
    final now = DateTime.now();
    final initial = _due ?? DateTime(now.year, now.month, now.day, 9);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final day = _due ?? now;
      _due = DateTime(day.year, day.month, day.day, picked.hour, picked.minute);
      _dueHasTime = true;
    });
  }

  void _setDueHasTime(bool value) {
    setState(() {
      _dueHasTime = value;
      final due = _due;
      if (due == null) return;
      if (value) {
        _due = DateTime(
          due.year,
          due.month,
          due.day,
          due.hour == 0 && due.minute == 0 ? 9 : due.hour,
          due.minute,
        );
      } else {
        _due = DateTime(due.year, due.month, due.day);
      }
    });
  }

  Future<void> _pickRepeat() async {
    final l = R9EditorStrings.of(context);
    final anchor = _ruleAnchor;
    if (anchor == null) {
      _showSnack(context, l.recurrenceNeedsDate);
      return;
    }
    final result = await showR9RepeatEditor(
      context,
      initial: _repeat,
      anchor: anchor,
      dateOnly: _ruleDateOnly,
      lockUnsupported: false,
    );
    if (result == null || !mounted) return;
    setState(() => _repeat = result.draft);
  }

  void _explainLockedRepeat() {
    final l = R9EditorStrings.of(context);
    _showSnack(
      context,
      _unknownLegacy ? l.legacyRecurrenceLocked : l.unsupportedRepeatRule,
    );
  }

  Future<void> _pickReminders(DateTime? anchor) async {
    final result = await showR9ReminderEditor(
      context,
      initial: _reminders,
      anchor: anchor,
    );
    if (result == null || !mounted) return;
    setState(() => _reminders = result);
  }

  String _spaceLabelFor(
    R9EditorStrings l,
    List<SpaceRecord> spaces,
    String slug,
  ) {
    if (slug == personalSpaceSlug) return l.spacePersonal;
    if (slug == sharedSpaceSlug) return l.spaceShared;
    for (final space in spaces) {
      if (space.slug == slug) return space.name;
    }
    return slug;
  }

  String? _spaceLockReason(R9EditorStrings l, {required bool listen}) {
    final hierarchy = listen
        ? ref.watch(todoHierarchyProvider).valueOrNull
        : ref.read(todoHierarchyProvider).valueOrNull;
    final hasActiveParent = hierarchy != null
        ? (_todo.parentId != null && hierarchy.byId.containsKey(_todo.parentId!))
        : _hasActiveParent;
    final hasActiveChildren = hierarchy != null
        ? hierarchy.childrenOf(_todo.id).isNotEmpty
        : _hasActiveChildren;
    if (hasActiveParent) return l.spaceLockedSubtask;
    if (hasActiveChildren) return l.spaceLockedHasSubtasks;
    return null;
  }

  List<DateTime> _changedOrNewReminderTriggers() {
    final initialById = {for (final row in _initialReminders) row.id: row};
    final triggers = <DateTime>[];
    for (final draft in _reminders) {
      final id = draft.id;
      if (id == null) {
        triggers.add(draft.triggerTime);
        continue;
      }
      final before = initialById[id];
      if (before != null &&
          before.triggerTime.millisecondsSinceEpoch !=
              draft.triggerTime.millisecondsSinceEpoch) {
        triggers.add(draft.triggerTime);
      }
    }
    return triggers;
  }

  Future<void> _pickSpace() async {
    final l = R9EditorStrings.of(context);
    final lockReason = _spaceLockReason(l, listen: false);
    if (lockReason != null) {
      _showSnack(context, lockReason);
      return;
    }
    final spaces = await ref.read(spacesProvider.future);
    if (!mounted) return;
    final picked = await _showR9Dialog<String>(
      context,
      maxWidth: 380,
      builder: (dialogContext) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DialogHead(
            title: l.spacePickerTitle,
            onClose: () => Navigator.of(dialogContext).pop(),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final space in spaces)
                    InkWell(
                      borderRadius: BorderRadius.circular(
                        dialogContext.r9.r(R9Size.r4),
                      ),
                      onTap: () => Navigator.of(dialogContext).pop(space.slug),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 48),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          children: [
                            Icon(
                              space.slug == sharedSpaceSlug
                                  ? Icons.inbox_outlined
                                  : space.slug == personalSpaceSlug
                                  ? Icons.person_outline
                                  : Icons.workspaces_outline,
                              size: 16,
                              color: dialogContext.r9.muted,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _spaceLabelFor(l, spaces, space.slug),
                                    style: R9Type.body.copyWith(
                                      color: dialogContext.r9.ink2,
                                    ),
                                  ),
                                  if (!isBuiltInSpaceSlug(space.slug))
                                    Text(
                                      space.slug,
                                      style: R9Type.micro.copyWith(
                                        color: dialogContext.r9.faint,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (_spaceSlug == space.slug)
                              Icon(
                                Icons.check,
                                size: 15,
                                color: dialogContext.r9.primary,
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() => _spaceSlug = picked);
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

  Future<void> _pickTags() async {
    final picked = await showR9TagEditor(context, ref, initial: _tagIds);
    if (picked == null || !mounted) return;
    setState(() => _tagIds = picked);
  }

  Future<void> _addAttachment() async {
    final l = R9EditorStrings.of(context);
    try {
      final draft = await r9PickAttachmentDraft();
      if (draft == null || !mounted) return;
      setState(() => _attachments.add(draft));
    } catch (error) {
      debugPrint('r9 todo editor: file pick failed: $error');
      if (mounted) _showSnack(context, l.filePickFailed);
    }
  }

  Future<void> _save() async {
    if (_saving || _loading) return;
    final l = R9EditorStrings.of(context);
    final title = _title.text.trim();
    if (title.isEmpty) {
      _showSnack(context, l.titleRequired);
      return;
    }
    final start = _todo.startDate;
    if (start != null && _due != null && start.isAfter(_due!)) {
      _showSnack(context, l.startAfterDue);
      return;
    }
    if (!_unknownLegacy && _hasRule && _ruleAnchor == null) {
      _showSnack(context, l.recurrenceNeedsDate);
      return;
    }
    final isRecurringTarget = _unknownLegacy ? r9TodoRecurring(_todo) : _hasRule;
    if (findPastOneTimeReminder(
          _changedOrNewReminderTriggers(),
          isRecurring: isRecurringTarget,
          now: ref.read(reminderNowProvider)(),
        ) !=
        null) {
      _showSnack(context, l.reminderInPast);
      return;
    }
    // Guard before the first await: the calendar read is asynchronous, and two
    // quick taps used to both pass the check and create two writes.
    setState(() => _saving = true);
    final stagedFiles = <String?>[];
    final uploaded = <({int id, List<int>? bytes})>[];
    final removedAttachments = <AttachmentResidue?>[];
    try {
      final calendars = await ref.read(calendarsProvider.future);
      if (!mounted) return;
      if (!calendars.any((calendar) => calendar.id == _calendarId)) {
        _showNoCalendarSnack(context, ref, l);
        return;
      }
      final initialCompleted = _todo.status == 'COMPLETED';
      final targetCompleted = _status == 'COMPLETED';
      final completing = targetCompleted != initialCompleted;
      final repeatChanged = !_sameRepeat(_initialRepeat, _repeat);

      // R9.1 §13.5.1: an occurrence opened from a confirmed recurring series
      // chooses how far the edit reaches before anything is written.
      final occurrenceId = widget.occurrenceId;
      final existingSpec =
          r9TodoRecurring(_todo) && !_unknownLegacy && occurrenceId != null
          ? _existingSpec(_todo)
          : null;
      final target = existingSpec == null
          ? null
          : occurrenceForId(existingSpec, occurrenceId!);
      var scope = _EditScope.entireSeries;
      RecurrenceSpec? remainder;
      var scoped = false;
      if (existingSpec != null && target != null) {
        final db = ref.read(databaseProvider);
        final syncId = _todo.syncId;
        final states = syncId == null || syncId.isEmpty
            ? const <TaskInstanceState>[]
            : await (db.select(
                db.taskInstanceStates,
              )..where((row) => row.todoSyncId.equals(syncId))).get();
        final targetIsCompleted = states.any(
          (state) =>
              state.occurrenceId == occurrenceId && state.status == 'completed',
        );
        final index = seriesIndex(existingSpec, target);
        final isFirst = index == 0;
        remainder = _buildRemainder(
          existing: existingSpec,
          target: target,
          repeatChanged: repeatChanged,
        );
        final followingNeedsRepeat =
            repeatChanged && (_repeat.isNone || _repeat.isUnsupported);
        final followingBlocked =
            remainder != null &&
            !isFirst &&
            _completedAfterTargetUnrepresentable(target, remainder, states);
        if (!mounted) return;
        final picked = await _pickEditScope(
          l,
          thisEnabled: !targetIsCompleted,
          repeatChanged: repeatChanged,
          followingEnabled:
              !followingNeedsRepeat &&
              !followingBlocked &&
              (isFirst || remainder != null),
          followingNote: followingNeedsRepeat
              ? l.scopeFollowingNeedsRepeat
              : followingBlocked
              ? l.scopeFollowingLocked
              : null,
        );
        if (picked == null || !mounted) return;
        // The first occurrence has nothing before it to keep: "this and
        // following" is the whole series.
        scope = picked == _EditScope.thisAndFollowing && isFirst
            ? _EditScope.entireSeries
            : picked;
        scoped = true;
      }

      // A recurring completion must name its instance. Resolve that choice
      // before the transaction: a picker inside a write would hold it open.
      // Scoped splits write their own record and never complete the series.
      String? completionOccurrence;
      if (!scoped &&
          completing &&
          targetCompleted &&
          r9TodoRecurring(_todo) &&
          _todo.status != 'COMPLETED') {
        final selected = await showR9OccurrencePicker(
          context,
          ref,
          todo: _todo,
        );
        if (selected == null || !mounted) {
          return;
        }
        completionOccurrence = selected.occurrenceId;
      }

      final due = _unknownLegacy
          ? null
          : dueValueFor(_due, withTime: _dueHasTime);
      final notes = _notes.text.trim();
      final autonomy = _aiAutonomy;
      final autonomyReason = _autonomyReasonForSave();
      final newAttachmentBytes = await _resolveNewAttachmentBytes();
      final db = ref.read(databaseProvider);

      if (scoped && scope != _EditScope.entireSeries) {
        if (scope == _EditScope.thisOccurrence &&
            findPastOneTimeReminder(
                  _changedOrNewReminderTriggers(),
                  isRecurring: false,
                  now: ref.read(reminderNowProvider)(),
                ) !=
                null) {
          if (mounted) _showSnack(context, l.reminderInPast);
          return;
        }
        final dueAnchored =
            existingSpec!.anchor.source == RecurrenceAnchorSource.due;
        // "This occurrence" can move its single deadline freely; "this and
        // following" only moves the series anchor when the series is
        // due-anchored and the deadline still exists.
        final dueEdited = scope == _EditScope.thisOccurrence
            ? _dueFieldsChanged
            : dueAnchored && _dueFieldsChanged && due != null;
        final dueHasTimeValue = dueEdited
            ? dueKindFor(due, withTime: _dueHasTime)
            : !_ruleDateOnly;
        final edits = TodosCompanion(
          summary: Value(title),
          description: Value(notes.isEmpty ? null : notes),
          calendarId: Value(_calendarId),
          spaceId: Value(_spaceSlug),
          priority: Value(_priority),
          effortMinutes: Value(_effortMinutes),
          aiAutonomy: Value(autonomy),
          aiAutonomyReason: Value(autonomyReason),
          status: scope == _EditScope.thisOccurrence
              ? Value(_status)
              : const Value.absent(),
          dueDate: dueEdited ? Value(due) : const Value.absent(),
          dueHasTime: Value(dueHasTimeValue),
          updatedAt: Value(DateTime.now()),
        );
        // Both scoped splits carry the existing attachments onto the new
        // record: the series keeps its copies, and the fork/new series must
        // not silently lose files the user already attached.
        final copied = await _resolveKeptAttachmentBytes(l);
        if (copied == null || !mounted) return;
        await RecordScope.run(db, (tx) async {
          final int newId;
          if (scope == _EditScope.thisOccurrence) {
            newId = await ref.read(splitTodoOccurrenceProvider)(
              todoId: _todo.id,
              occurrenceId: occurrenceId!,
              edits: edits,
              copyTags: false,
              copyReminders: false,
            );
          } else {
            newId = await ref.read(splitTodoSeriesProvider)(
              todoId: _todo.id,
              occurrenceId: occurrenceId!,
              edits: edits,
              remainder: remainder!,
              copyTags: false,
              copyReminders: false,
            );
          }
          await _writeAssociationsToNewTodo(
            tx,
            newTodoId: newId,
            newAttachmentBytes: newAttachmentBytes,
            copiedAttachments: copied,
            stagedFiles: stagedFiles,
            uploaded: uploaded,
          );
        });
      } else {
        final recurrenceSpec = _unknownLegacy
            ? null
            : _buildSpec(l, preserveRule: !repeatChanged);
        if (!_unknownLegacy && _hasRule && recurrenceSpec == null) {
          return;
        }
        final rawRule = _unknownLegacy
            ? null
            : !repeatChanged || _repeat.isUnsupported
            ? (_todo.recurrenceRule ?? _todo.rrule)
            : (_repeat.isNone ? null : recurrenceSpec?.rule.canonical);
        // One transaction owns the completion, the row and every association.
        // A failed write leaves the stored record untouched instead of a
        // completed status over an unedited form.
        await RecordScope.run(db, (tx) async {
          if (completing) {
            await ref.read(toggleTodoProvider)(
              id: _todo.id,
              isCompleted: targetCompleted,
              occurrenceId: targetCompleted ? completionOccurrence : null,
            );
          }
          await ref.read(updateTodoProvider)(
            _todo.id,
            TodosCompanion(
              summary: Value(title),
              description: Value(notes.isEmpty ? null : notes),
              calendarId: Value(_calendarId),
              spaceId: Value(_spaceSlug),
              priority: Value(_priority),
              effortMinutes: Value(_effortMinutes),
              aiAutonomy: Value(autonomy),
              aiAutonomyReason: Value(autonomyReason),
              status: targetCompleted ? const Value.absent() : Value(_status),
              dueDate: _unknownLegacy ? const Value.absent() : Value(due),
              dueHasTime: _unknownLegacy
                  ? const Value.absent()
                  : Value(dueKindFor(due, withTime: _dueHasTime)),
              rrule: _unknownLegacy ? const Value.absent() : Value(rawRule),
              updatedAt: Value(DateTime.now()),
            ),
            recurrenceSpec: recurrenceSpec,
            replaceRecurrence: !_unknownLegacy,
          );
          await _saveTags();
          await _saveReminders();
          await _saveAttachments(
            tx,
            newAttachmentBytes,
            stagedFiles,
            uploaded,
            removedAttachments,
          );
        });
      }
      await ref.read(uploadAttachmentsProvider)(uploaded);
    } on PastReminderTriggerException catch (error) {
      await ref.read(discardStagedFilesProvider)(stagedFiles);
      debugPrint('r9 todo editor: reminder in past: $error');
      if (mounted) _showSnack(context, l.reminderInPast);
      return;
    } on ArgumentError catch (error) {
      await ref.read(discardStagedFilesProvider)(stagedFiles);
      debugPrint('r9 todo editor: save refused (argument): $error');
      if (mounted) {
        final message = '${error.message ?? error}';
        _showSnack(
          context,
          message.contains("subtask must stay in its parent's space")
              ? l.spaceLockedSubtask
              : message.contains("space must match its children's space")
              ? l.spaceLockedHasSubtasks
              : l.saveFailed,
        );
      }
      return;
    } on StateError catch (error) {
      await ref.read(discardStagedFilesProvider)(stagedFiles);
      debugPrint('r9 todo editor: save refused: $error');
      if (mounted) {
        final message = error.message;
        _showSnack(
          context,
          message.startsWith('The new rule cannot represent')
              ? l.seriesHistoryConflict
              : message.startsWith('A completed occurrence is history')
              ? l.scopeCompletedLocked
              : message.startsWith('This is the first occurrence')
              ? (l.zh
                    ? '这是第一次重复，请直接编辑整个系列。'
                    : 'This is the first occurrence; edit the entire series instead.')
              : message.startsWith('A confirmed recurrence is required')
              ? l.legacyRecurrenceLocked
              : message.startsWith('Occurrence does not belong')
              ? l.scopeFollowingLocked
              : l.saveFailed,
        );
      }
      return;
    } catch (error) {
      await ref.read(discardStagedFilesProvider)(stagedFiles);
      debugPrint('r9 todo editor: save failed: $error');
      if (mounted) _showSnack(context, l.saveFailed);
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // Committed. A failed local cleanup is not a failed save: reporting it as
    // one made the user retry an edit that had already landed.
    final discardResidue = ref.read(discardAttachmentResidueProvider);
    for (final residue in removedAttachments) {
      try {
        await discardResidue(residue);
      } catch (error) {
        debugPrint('r9 todo editor: attachment cleanup failed: $error');
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  /// The scope chooser for an occurrence of a confirmed recurring series.
  Future<_EditScope?> _pickEditScope(
    R9EditorStrings l, {
    required bool thisEnabled,
    required bool repeatChanged,
    required bool followingEnabled,
    String? followingNote,
  }) {
    return _showR9Dialog<_EditScope>(
      context,
      maxWidth: 440,
      builder: (_) => _EditScopeDialog(
        l: l,
        thisEnabled: thisEnabled,
        thisNote: !thisEnabled
            ? l.scopeCompletedLocked
            : repeatChanged
            ? l.repeatNotChangedForThis
            : null,
        followingEnabled: followingEnabled,
        followingNote: followingNote,
      ),
    );
  }

  /// Whether the user changed the deadline or its clock in this session.
  /// The editor loads the series' own deadline, so an untouched field on a
  /// later occurrence must not be mistaken for an edit.
  bool get _dueFieldsChanged {
    if (_unknownLegacy) return false;
    final initialDue = dueValueFor(
      _todo.dueDate,
      withTime: dueHasClock(_todo.dueDate, explicit: _todo.dueHasTime),
    );
    final edited = dueValueFor(_due, withTime: _dueHasTime);
    return edited?.millisecondsSinceEpoch != initialDue?.millisecondsSinceEpoch;
  }

  static DateTime? _targetDue(RecurrenceOccurrence target) {
    final nominal = target.nominal;
    if (nominal is LocalDate) {
      return DateTime(nominal.year, nominal.month, nominal.day);
    }
    if (nominal is LocalDateTime) {
      final instant = target.resolvedInstant;
      if (instant != null) return instant.toLocal();
      return DateTime(
        nominal.year,
        nominal.month,
        nominal.day,
        nominal.hour,
        nominal.minute,
      );
    }
    return null;
  }

  /// The rule the remainder series keeps when editing "this and following".
  ///
  /// The pattern comes from the edited repeat draft, or from the original rule
  /// with its remaining COUNT when the repeat did not change. The anchor moves
  /// to the target occurrence (or to the edited deadline for a due-anchored
  /// series), so the new series starts where the user is standing.
  RecurrenceSpec? _buildRemainder({
    required RecurrenceSpec existing,
    required RecurrenceOccurrence target,
    required bool repeatChanged,
  }) {
    if (_unknownLegacy) return null;
    if (repeatChanged && (_repeat.isNone || _repeat.isUnsupported)) {
      return null;
    }
    final dateOnly = _ruleDateOnly;
    final valueType = dateOnly
        ? RecurrenceValueType.date
        : RecurrenceValueType.dateTime;
    final dueAnchored = existing.anchor.source == RecurrenceAnchorSource.due;
    final editedDue = dueValueFor(_due, withTime: _dueHasTime);
    final dueEdited = dueAnchored && _dueFieldsChanged && editedDue != null;
    final effectiveDue = dueEdited ? editedDue : _targetDue(target);
    final RecurrenceLocalValue anchorValue;
    if (dueEdited) {
      final local = effectiveDue!.toLocal();
      anchorValue = dateOnly
          ? LocalDate(local.year, local.month, local.day)
          : LocalDateTime(
              local.year,
              local.month,
              local.day,
              local.hour,
              local.minute,
              0,
            );
    } else {
      anchorValue = target.nominal;
    }
    if (anchorValue is LocalDate && !dateOnly) return null;
    if (anchorValue is LocalDateTime && dateOnly) return null;
    final String rawRule;
    if (repeatChanged) {
      final anchor = effectiveDue ?? _ruleAnchor;
      if (anchor == null) return null;
      final raw = _repeat.toRrule(valueType: valueType, anchor: anchor);
      if (raw == null) return null;
      rawRule = raw;
    } else {
      final base = remainderSpec(existing, target);
      if (base == null) return null;
      rawRule = base.rule.canonical;
    }
    try {
      return RecurrenceSpec.parse(
        anchor: RecurrenceAnchor(
          source: existing.anchor.source,
          value: anchorValue,
        ),
        timeZone: existing.timeZone,
        rrule: rawRule,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _completedAfterTargetUnrepresentable(
    RecurrenceOccurrence target,
    RecurrenceSpec remainder,
    List<TaskInstanceState> states,
  ) {
    for (final state in states) {
      if (state.status != 'completed') continue;
      final parsed = OccurrenceId.parse(state.occurrenceId);
      if (parsed.nominal.canonical.compareTo(target.nominal.canonical) < 0) {
        continue;
      }
      try {
        if (!isOccurrenceValidForSpec(remainder, state.occurrenceId)) {
          return true;
        }
      } catch (_) {
        return true;
      }
    }
    return false;
  }

  /// Bytes of the attachments a split must carry to the new record. Null when
  /// one exists only on another device — the save stops instead of dropping it.
  Future<List<({R9AttachmentDraft draft, List<int> bytes})>?>
  _resolveKeptAttachmentBytes(R9EditorStrings l) async {
    final load = ref.read(loadAttachmentBytesProvider);
    final out = <({R9AttachmentDraft draft, List<int> bytes})>[];
    for (final draft in _attachments) {
      final id = draft.id;
      if (id == null) continue;
      final bytes = await load(id);
      if (bytes == null) {
        if (mounted) _showSnack(context, l.attachmentUnavailable);
        return null;
      }
      out.add((draft: draft, bytes: bytes));
    }
    return out;
  }

  /// Writes the form's final tags, reminders and attachments onto the record a
  /// scoped split created, leaving the original series untouched.
  Future<void> _writeAssociationsToNewTodo(
    RecordScope tx, {
    required int newTodoId,
    required List<List<int>> newAttachmentBytes,
    required List<({R9AttachmentDraft draft, List<int> bytes})>
    copiedAttachments,
    required List<String?> stagedFiles,
    required List<({int id, List<int>? bytes})> uploaded,
  }) async {
    final addTag = ref.read(addTagToTodoProvider);
    for (final tagId in _tagIds) {
      await addTag(todoId: newTodoId, tagId: tagId);
    }
    final createReminder = ref.read(createReminderProvider);
    final db = ref.read(databaseProvider);
    final newTodo = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(newTodoId))).getSingle();
    final newDue = newTodo.dueDate;
    final formDue = dueValueFor(_due, withTime: _dueHasTime);
    final initialReminderById = {
      for (final row in _initialReminders) row.id: row,
    };
    for (final draft in _reminders) {
      final before = draft.id == null ? null : initialReminderById[draft.id];
      final changed =
          before == null || !draft.triggerTime.isAtSameMomentAs(before.triggerTime);
      var offsetSeconds = !changed ? before.offsetSeconds : null;
      offsetSeconds ??= formDue?.difference(draft.triggerTime).inSeconds;
      final trigger = newDue != null && offsetSeconds != null
          ? newDue.subtract(Duration(seconds: offsetSeconds))
          : draft.triggerTime;
      await createReminder(
        parentType: 'todo',
        parentId: newTodoId,
        triggerTime: trigger,
        validateFuture: changed,
      );
    }
    final copiedById = {
      for (final item in copiedAttachments) item.draft.id!: item.bytes,
    };
    var newIndex = 0;
    for (final draft in _attachments) {
      final id = draft.id;
      final data = id != null ? copiedById[id] : newAttachmentBytes[newIndex++];
      if (data == null) continue;
      final stage = await ref.read(insertAttachmentRowProvider)(
        tx,
        parentType: 'todo',
        parentId: newTodoId,
        fileName: draft.fileName,
        mimeType: draft.mimeType,
        data: data,
        onFileWritten: stagedFiles.add,
      );
      uploaded.add((id: stage.id, bytes: data));
    }
  }

  Future<void> _saveTags() async {
    final removed = _initialTagIds.difference(_tagIds);
    final added = _tagIds.difference(_initialTagIds);
    for (final tagId in removed) {
      await ref.read(removeTagFromTodoProvider)(todoId: _todo.id, tagId: tagId);
    }
    for (final tagId in added) {
      await ref.read(addTagToTodoProvider)(todoId: _todo.id, tagId: tagId);
    }
  }

  Future<void> _saveReminders() async {
    final initialById = {for (final row in _initialReminders) row.id: row};
    final keptIds = {
      for (final draft in _reminders)
        if (draft.id != null) draft.id!,
    };
    for (final row in _initialReminders) {
      if (!keptIds.contains(row.id)) {
        await ref.read(deleteReminderProvider)(row.id);
      }
    }
    for (final draft in _reminders) {
      final id = draft.id;
      if (id == null) {
        await ref.read(createReminderProvider)(
          parentType: 'todo',
          parentId: _todo.id,
          triggerTime: draft.triggerTime,
        );
        continue;
      }
      final before = initialById[id];
      if (before != null &&
          before.triggerTime.millisecondsSinceEpoch !=
              draft.triggerTime.millisecondsSinceEpoch) {
        await ref.read(updateReminderProvider)(id, draft.triggerTime);
      }
    }
  }

  /// Resolves attachments added in this session before the transaction opens,
  /// so a missing source file fails the save while the form is still intact.
  Future<List<List<int>>> _resolveNewAttachmentBytes() async {
    final stage = ref.read(stageAttachmentProvider);
    final out = <List<int>>[];
    for (final draft in _attachments) {
      if (draft.id != null) continue;
      out.add(
        await stage(
          bytes: draft.bytes,
          sourcePath: draft.sourcePath,
          fileName: draft.fileName,
        ),
      );
    }
    return out;
  }

  Future<void> _saveAttachments(
    RecordScope tx,
    List<List<int>> newBytes,
    List<String?> stagedFiles,
    List<({int id, List<int>? bytes})> uploaded,
    List<AttachmentResidue?> removed,
  ) async {
    final deleteRow = ref.read(deleteAttachmentRowProvider);
    for (final row in _initialAttachments) {
      final kept = _attachments.any((draft) => draft.id == row.id);
      // The row leaves inside the transaction; its file and blob are not
      // database writes, so the caller cleans them up after commit.
      if (!kept) removed.add(await deleteRow(tx, row.id));
    }
    var index = 0;
    for (final draft in _attachments) {
      if (draft.id != null) continue;
      final data = newBytes[index++];
      final stage = await ref.read(insertAttachmentRowProvider)(
        tx,
        parentType: 'todo',
        parentId: _todo.id,
        fileName: draft.fileName,
        mimeType: draft.mimeType,
        data: data,
        onFileWritten: stagedFiles.add,
      );
      uploaded.add((id: stage.id, bytes: data));
    }
  }
}

/// How far a save from an occurrence reaches (R9.1 §13.5.1).
enum _EditScope { thisOccurrence, thisAndFollowing, entireSeries }

/// The three scopes, each with one plain sentence about what it touches.
/// A scope that would rewrite history ("this occurrence" on a completed
/// instance, "this and following" over completions the new rule cannot keep)
/// is shown disabled with the reason instead of failing after the tap.
class _EditScopeDialog extends StatelessWidget {
  const _EditScopeDialog({
    required this.l,
    required this.thisEnabled,
    required this.thisNote,
    required this.followingEnabled,
    required this.followingNote,
  });

  final R9EditorStrings l;
  final bool thisEnabled;
  final String? thisNote;
  final bool followingEnabled;
  final String? followingNote;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _DialogHead(
          title: l.editScopeTitle,
          onClose: () => Navigator.of(context).pop(),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l.editScopeBody,
                  style: R9Type.meta.copyWith(color: ds.muted),
                ),
                const SizedBox(height: 8),
                _option(
                  context,
                  scope: _EditScope.thisOccurrence,
                  title: l.scopeThisOnly,
                  body: l.scopeThisOnlyBody,
                  enabled: thisEnabled,
                  note: thisNote,
                ),
                _option(
                  context,
                  scope: _EditScope.thisAndFollowing,
                  title: l.scopeThisAndFollowing,
                  body: l.scopeFollowingBody,
                  enabled: followingEnabled,
                  note: followingNote,
                ),
                _option(
                  context,
                  scope: _EditScope.entireSeries,
                  title: l.scopeEntireSeries,
                  body: l.scopeEntireSeriesBody,
                  enabled: true,
                  note: null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _option(
    BuildContext context, {
    required _EditScope scope,
    required String title,
    required String body,
    required bool enabled,
    String? note,
  }) {
    final ds = context.r9;
    return InkWell(
      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
      onTap: enabled ? () => Navigator.of(context).pop(scope) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: R9Type.body.copyWith(
                fontWeight: FontWeight.w600,
                color: enabled ? ds.ink : ds.faint,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              body,
              style: R9Type.meta.copyWith(color: enabled ? ds.muted : ds.faint),
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  note,
                  style: R9Type.micro.copyWith(
                    color: enabled ? ds.warn : ds.faint,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// R9.1 §53: the optional one-line reason beside the judgement chips. Unlike
/// [_EditorInput] it caps the text at [maxLength] and grows to two lines, so
/// the saved value always fits the contract's 500-character bound.
class _AutonomyReasonInput extends StatelessWidget {
  const _AutonomyReasonInput({
    super.key,
    required this.label,
    required this.controller,
    required this.hint,
    required this.maxLength,
  });

  final String label;
  final TextEditingController controller;
  final String hint;
  final int maxLength;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: R9Type.fieldLabel.copyWith(color: ds.muted)),
          const SizedBox(height: 4),
          TextField(
            controller: controller,
            minLines: 1,
            maxLines: 2,
            maxLength: maxLength,
            style: R9Type.body.copyWith(color: ds.ink),
            decoration: InputDecoration(
              isCollapsed: true,
              hintText: hint,
              hintStyle: R9Type.body.copyWith(color: ds.faint),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              counterText: '',
            ),
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: ds.lineSoft),
        ],
      ),
    );
  }
}
