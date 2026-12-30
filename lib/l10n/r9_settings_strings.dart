import 'dart:ui' show Locale;

import '../domain/services/tabular_import/tabular_import_model.dart';

/// R9.1 settings & management copy, in Simplified Chinese and English.
///
/// The settings subtree is fully localized: every user-visible string in
/// `lib/ui/r9/pages/settings*` comes from this table, never from a literal in
/// the widget tree. That keeps the raw-text guard honest and lets the whole
/// management surface switch language with the rest of the app.
class R9SettingsStrings {
  const R9SettingsStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  /// Public form of [_t] for extensions in sibling files (e.g. the Me hub).
  String tr(String zh, String en) => _t(zh, en);

  // ---------------------------------------------------------------- sections

  String get settingsTitle => _t('设置', 'Settings');
  String get backToWorkspace => _t('返回工作区', 'Back to workspace');
  String get back => _t('返回', 'Back');
  String get close => _t('关闭', 'Close');
  String get cancel => _t('取消', 'Cancel');
  String get save => _t('保存', 'Save');
  String get saving => _t('保存中…', 'Saving…');
  String get create => _t('创建', 'Create');
  String get delete => _t('删除', 'Delete');
  String get ok => _t('知道了', 'OK');
  String get retry => _t('重试', 'Retry');
  String get error => _t('操作失败，请重试', 'Something went wrong. Try again.');
  String get loading => _t('加载中…', 'Loading…');
  String get notSet => _t('未设置', 'Not set');
  String get defaultBadge => _t('默认', 'Default');

  String get sectionGeneral => _t('通用', 'General');
  String get sectionAppearance => _t('外观', 'Appearance');
  String get sectionTodo => _t('待办', 'Todos');
  String get sectionCalendar => _t('日历', 'Calendars');
  String get sectionTags => _t('标签', 'Tags');
  String get sectionSpaces => _t('空间', 'Spaces');
  String get sectionTemplates => _t('待办模板', 'Todo templates');
  String get sectionData => _t('数据', 'Data');
  String get sectionNotifications => _t('通知与响铃', 'Notifications & ringing');
  /// Short label for the desktop settings left column, where the full English
  /// name crowds the 212px rail. The section heading keeps the full name.
  String get sectionNotificationsNav => _t('通知与响铃', 'Notifications');
  String get sectionPrivacy => _t('隐私与安全', 'Privacy & security');
  String get sectionTrash => _t('回收站', 'Trash');
  String get sectionAbout => _t('关于', 'About');
  String get sectionAi => _t('AI 助手', 'AI assistant');

  String itemsCount(int count) =>
      _t('$count 项', '$count item${count == 1 ? '' : 's'}');

  String get accountAndSync => _t('同步', 'Sync');
  String get statTodos => _t('待办', 'Todos');
  String get statEvents => _t('日程', 'Events');
  String get statCalendars => _t('日历', 'Calendars');
  String get statTags => _t('标签', 'Tags');
  String get statTrash => _t('回收站', 'Trash');

  // -------------------------------------------------------------- appearance

  String get appearanceIntro => _t(
    '深浅模式、主题风格、强调色与字号。主题风格会同时改变浅色与深色的整套配色。',
    'Light/dark mode, theme style, accent and text size. A theme style changes the full light and dark palette together.',
  );
  String get generalIntro => _t(
    '界面语言、启动页面与导航顺序。启动页面的选项顺序跟随底部导航与桌面顶栏的拖拽顺序。',
    'Interface language, start page and navigation order. Start-page choices follow the order you drag the bottom navigation or desktop top bar into.',
  );
  String get themeSystem => _t('跟随系统', 'System');
  String get themeLight => _t('浅色', 'Light');
  String get themeDark => _t('深色', 'Dark');
  String get styleSection => _t('主题风格', 'Theme style');
  String get themePreviewTitle => _t('预览', 'Preview');
  String get themePreviewBody => _t(
    '这套主题的实际纸面、正文、强调色与状态色。',
    'Live paper, text, accent and status colours of this theme.',
  );
  String get themePreviewAction => _t('主按钮', 'Action');
  String styleName(String zhName, String enName) => _t(zhName, enName);
  String get accentSection => _t('强调色', 'Accent');
  String get languageSystem => _t('跟随系统', 'System');
  String get languageZh => _t('简体中文', '简体中文');
  String get languageEn => _t('English', 'English');
  String get startupToday => _t('今天', 'Today');
  String get startupTodo => _t('待办', 'Todos');
  String get startupCalendar => _t('日历', 'Calendars');
  String get startupMe => _t('我的', 'Me');
  String get languageNote => _t(
    // The prototype freezes its UI to Chinese; the shipped app really switches
    // languages, so it keeps the honest copy instead of the prototype note.
    '界面语言会立即切换整套文案，并记住你的选择。',
    'The interface switches language immediately and remembers the choice.',
  );
  String get startupNote =>
      _t('下次打开应用时落在该页面。', 'The app opens on this page next time.');
  String get startupDragNote => _t(
    '底部导航栏可长按拖拽调整顺序，桌面顶栏标签可用鼠标直接拖拽；两端共享同一顺序。',
    'Long-press and drag the bottom navigation, or drag the desktop top-bar tabs with a mouse; both share one order.',
  );
  String get navOrderSection => _t('导航顺序', 'Navigation order');
  String get onboardingSection => _t('新手引导', 'Getting started');
  String get onboardingNote => _t(
    '首次打开时显示三页简短引导，不会索取任何权限。可以随时在这里重新查看。',
    'A three-page guide appears on first launch and never asks for permissions. You can replay it here at any time.',
  );
  String get replayOnboarding => _t('重新查看新手引导', 'Replay the guide');
  String get resetNavOrder => _t('恢复默认顺序', 'Reset order');
  String get navOrderReset => _t('已恢复默认顺序。', 'Navigation order reset.');
  String get themeSection => _t('主题', 'Theme');
  String get fontSizeSection => _t('字号', 'Text size');
  String get fontSizeNote => _t(
    '在系统字号基础上再放大，所有页面一起生效。',
    'Scales text on top of your system setting across every page.',
  );
  String get languageSection => _t('界面语言', 'Language');
  String get startupSection => _t('启动页面', 'Start page');
  String accentName(String zhName, String enName) => _t(zhName, enName);

  // -------------------------------------------------------------------- todo

  String get todoIntro => _t(
    '只保留真正影响日常浏览的偏好。',
    'Only the preferences that change how the day-to-day list reads.',
  );
  String get showCompleted => _t('显示已完成待办', 'Show completed todos');
  String get sixThings => _t('六件事模式', 'Six Things mode');
  String get sixThingsDesc => _t(
    '在待办页只突出最重要的六件事。',
    'Keep the six most important items in focus on the Todos page.',
  );
  String get listCalendarName => _t('列表显示日历名', 'Show calendar name in lists');
  String get listCalendarNameDesc =>
      _t('每行副标题里显示它属于哪个日历。', 'Print which calendar each row belongs to.');
  String get listDueTime => _t('列表显示截止时间', 'Show deadline in lists');
  String get listDueTimeDesc =>
      _t('每行右侧显示截止日期与时间。', 'Print the deadline on the right of each row.');
  String get showCompletedNote => _t(
    '隐藏已完成只影响显示；完成与撤销仍然可用。',
    'Hiding completed rows only changes what is drawn; completing and undoing still work.',
  );
  String get sixThingsNote => _t(
    '六件事模式是一个已保存的开关，属于待办页的浏览方式。',
    'Six Things is a saved switch that changes how the Todos page is browsed.',
  );
  String get seriesCap => _t('每个系列最多显示', 'Rows per series');
  String get seriesCapDesc => _t(
    '同一系列的遗漏记录最多显示几条，其余折成“还有 N 条”。只影响显示。',
    'How many missed occurrences of one series a list shows; the rest fold into “N more”. Display only.',
  );
  String get seriesCapAll => _t('全部', 'All');
  String get overdueLookback => _t('逾期回看', 'Overdue lookback');
  String get overdueLookbackDesc => _t(
    '逾期待办和遗漏的重复待办最多回看几天；更早的仍保留在数据里，只是不在列表显示。',
    'How many days back overdue to-dos and missed occurrences are shown; older ones stay stored, just hidden from lists.',
  );
  String daysChoice(int days) => _t('$days 天', '$days d');
  String get upcomingWindow => _t('未来预览', 'Upcoming preview');
  String get upcomingWindowDesc => _t(
    '打开重复系列的“选择日期”时，向前展开未来多少天。',
    'How many days ahead a series expands when choosing an occurrence.',
  );
  String get upcomingYear => _t('1 年', '1y');
  String get todoSort => _t('待办排序', 'To-do order');
  String get todoSortDesc => _t(
    '选择分组内的排列方式：默认、按预计工作量、按创建时间，或自定义拖动；置顶与置底的条目始终排在最前和最后。',
    'How rows are ordered inside each group: default, estimated effort, creation time, or your own drag order; pinned rows always stay first or last.',
  );
  String get todoSortDefault => _t('默认', 'Default');
  String get todoSortAsc => _t('少 → 多', 'Low → High');
  String get todoSortDescLabel => _t('多 → 少', 'High → Low');
  String get todoSortCreated => _t('最新创建', 'Newest');
  String get todoSortCustom => _t('自定义', 'Custom');
  String get todoSortCustomHint => _t(
    '自定义排序下，拖动每行右侧的手柄调整顺序；拖动已置顶的条目会取消置顶。',
    'In custom order, drag the handle on each row to reorder; dragging a pinned row unpins it.',
  );
  String get newTodoDefaultsSection => _t('新建默认', 'New item defaults');
  String get autoCompleteParent =>
      _t('子任务全部完成后自动完成父待办', 'Complete the parent when all subtasks are done');
  String get autoCompleteParentDesc => _t(
    '打开后，最后一个子任务完成时父待办会一并完成；重新打开任一子任务时父待办自动恢复。',
    'When on, finishing the last subtask completes the parent to-do; reopening a subtask reopens the parent.',
  );
  String get defaultReminder => _t('新建默认提醒时间', 'Default reminder time');
  String get defaultReminderDesc => _t(
    '新建待办或日程未设置提醒时，在截止日或日程当天按此时间提醒；只对之后新建的事项生效。',
    'When a new to-do or event has no reminder, remind at this clock time on its due or event day; applies to new items only.',
  );
  String get defaultReminderOff => _t('未设置', 'Off');
  String get defaultReminderClear => _t('清除', 'Clear');

  // ---------------------------------------------------------------- calendar

  String get calendarTitle => _t('日历', 'Calendars');
  String get calendarIntro => _t(
    '创建、改名、换色、设为默认与删除。默认日历决定新建对象的归属。',
    'Create, rename, recolour, set the default and delete. The default calendar decides where new objects land.',
  );
  String get myCalendars => _t('我的日历', 'My calendars');
  String get newCalendar => _t('新建日历', 'New calendar');
  String get editCalendar => _t('编辑日历', 'Edit calendar');
  String get calendarName => _t('名称', 'Name');
  String get calendarNameHint => _t('例如 项目 A', 'e.g. Project A');
  String get colorLabel => _t('颜色', 'Colour');
  String get setDefaultCalendar => _t('设为默认日历', 'Set as default');
  String get alreadyDefault => _t('已是默认', 'Already default');
  String get deleteCalendar => _t('删除这个日历', 'Delete this calendar');
  String get calendarDeleteNote => _t(
    '删除非空日历时只能「移动内容」或「连同内容移入回收站」。最后一个日历不能删除。',
    'A calendar with contents can only be deleted by moving them or sending them to the trash. The last calendar cannot be deleted.',
  );
  String get onlyCalendarNote => _t(
    '至少保留一个日历，最后一个不能删除。',
    'At least one calendar must remain; the last one cannot be deleted.',
  );
  String get visibleInCalendar => _t('在日历中显示', 'Show in Calendar');
  String get hiddenInCalendar => _t('已从日历隐藏', 'Hidden in Calendar');
  String get calendarVisibilityNote => _t(
    '显示/隐藏只影响「日历」与「今天」的浏览；待办页仍可管理这些对象，归属不变。',
    'Showing or hiding affects the Calendar and Today views; the Todo pages still let you manage those items, and ownership does not change.',
  );
  String get cannotHideLastCalendar =>
      _t('至少保留一个可见日历。', 'Keep at least one calendar visible.');
  String get moveContents => _t('移动内容', 'Move contents');
  String get moveContentsTo => _t('移动到哪个日历', 'Move contents to');
  String get deleteCalendarAndContents =>
      _t('连同内容移入回收站', 'Delete calendar and trash contents');
  String calendarHasContents(int count) => _t(
    '这个日历里还有 $count 项内容。删除前先决定如何处理它们。',
    'This calendar still holds $count item${count == 1 ? '' : 's'}. Decide what happens to them before deleting.',
  );
  String get calendarNameRequired => _t('请输入日历名称。', 'Enter a calendar name.');
  String get duplicateCalendar =>
      _t('已有同名日历。', 'A calendar with that name already exists.');
  String get cannotDeleteOnlyCalendar => _t(
    '至少保留一个日历，最后一个不能删除。',
    'At least one calendar must remain; the last one cannot be deleted.',
  );
  String createdCalendar(String name) =>
      _t('已创建日历「$name」', 'Created calendar “$name”');
  String renamedCalendar(String name) =>
      _t('已改名为「$name」', 'Renamed to “$name”');
  String defaultChanged(String name) =>
      _t('默认日历已改为「$name」', 'Default calendar is now “$name”');
  String deletedCalendar(String name) =>
      _t('已删除日历「$name」', 'Deleted calendar “$name”');

  // -------------------------------------------------------------------- tags

  String get tagsTitle => _t('标签', 'Tags');
  String get tagsIntro => _t(
    '名称与颜色都作用于所有引用它的待办与日程。',
    'The name and colour apply everywhere the tag is used, on todos and events alike.',
  );
  String get allTags => _t('全部标签', 'All tags');
  String get newTag => _t('新建标签', 'New tag');
  String get editTag => _t('编辑标签', 'Edit tag');
  String get tagName => _t('名称', 'Name');
  String get tagNameHint => _t('例如 论文', 'e.g. Thesis');
  String get deleteTag => _t('删除标签', 'Delete tag');
  String get noTags => _t('还没有标签', 'No tags yet');
  String get tagEmptyHint => _t(
    '新建标签后可在待办与日程里选用。',
    'Create a tag and it becomes available on todos and events.',
  );
  String tagDeleteBody(String name) => _t(
    '会从所有引用「$name」的对象上解除这个标签；对象本身不变。',
    '“$name” will be removed from every object that uses it; the objects themselves stay.',
  );
  String get tagNameRequired => _t('请输入标签名称。', 'Enter a tag name.');
  String get duplicateTag =>
      _t('已有同名标签。', 'A tag with that name already exists.');
  String get tagNameTooLong => _t('标签名称过长。', 'That tag name is too long.');
  String createdTag(String name) => _t('已创建标签「$name」', 'Created tag “$name”');
  String renamedTag(String name) => _t('已改名为「$name」', 'Renamed to “$name”');
  String deletedTag(String name) => _t('已删除标签「$name」', 'Deleted tag “$name”');

  // ----------------------------------------------------------------- templates

  String get templatesTitle => _t('待办模板', 'Todo templates');
  String get templatesIntro => _t(
    '模板保存标题、备注、优先级、预计工作量、日历、标签与子任务；套用时不会改变截止、计划、提醒或重复。',
    'Templates store the title, notes, priority, estimated effort, calendar, tags and subtasks; applying one never changes the due date, planned time, reminders or repeat.',
  );
  String get allTemplates => _t('全部模板', 'All templates');
  String get newTemplate => _t('新建模板', 'New template');
  String get editTemplate => _t('编辑模板', 'Edit template');
  String get noTemplates => _t('还没有模板', 'No templates yet');
  String get templateEmptyHint => _t(
    '在新建或编辑待办时点「存为模板」，之后可在这里管理。',
    'Use “Save as template” while creating or editing a to-do; manage saved templates here.',
  );
  String get deleteTemplate => _t('删除模板', 'Delete template');
  String templateDeleteBody(String name) => _t(
    '「$name」会从模板列表移除；用它创建的待办不受影响。',
    '“$name” will be removed from the template list; to-dos created from it stay unchanged.',
  );
  String deletedTemplate(String name) =>
      _t('已删除模板「$name」', 'Deleted template “$name”');
  String templateTagCount(int count) =>
      _t('$count 个标签', '$count tag${count == 1 ? '' : 's'}');
  String templateSubtaskCount(int count) =>
      _t('$count 个子任务', '$count subtask${count == 1 ? '' : 's'}');
  String get templateDefaultCalendarName => _t('默认日历', 'Default calendar');

  // -------------------------------------------------------------------- data

  String get dataTitle => _t('数据', 'Data');
  String get dataIntro => _t(
    '导入、导出与恢复是六个独立工作流：导入会先预览再确认，导出点击即生成文件，恢复会先校验并展示内容清单再确认。',
    'Import, export and restore are six independent workflows: imports preview before writing, exports produce the file on tap, and restore validates and lists the contents before you confirm.',
  );
  String get importIcs => _t('导入 ICS', 'Import ICS');
  String get importTabular => _t('导入 Excel / CSV', 'Import Excel / CSV');
  String get importTabularDesc => _t(
    '批量导入待办清单，可中断续传',
    'Bulk-import a to-do list; resumes where it stopped',
  );
  String get exportTabular => _t('导出 Excel', 'Export Excel');
  String get exportTabularDesc => _t(
    '导出待办为 .xlsx 表格',
    'Export your to-dos as an .xlsx sheet',
  );
  String get exportIcs => _t('导出 ICS', 'Export ICS');
  String get exportBackup => _t('导出 DaySpark 备份', 'Export DaySpark backup');
  String get restoreBackup => _t('从备份恢复', 'Restore from backup');
  String get importIcsDesc =>
      _t('外部日历互操作', 'Bring in calendars from other apps');
  String get exportIcsDesc =>
      _t('用于其他日历应用', 'Open your calendars in another app');
  String get exportBackupDesc => _t(
    '完整 .zip 迁移包（含本机可读附件）',
    'A complete .zip package with locally readable attachments',
  );
  String get restoreBackupDesc => _t('校验后恢复当前数据', 'Validate, then restore');
  String get currentData => _t('当前数据', 'Current data');
  String get dataBackupNote => _t(
    '备份是 .zip 迁移包：包含待办（含计划执行与重复状态）、日程、日历、标签、空间、提醒、待办模板、回收站，以及本机仍可读取的附件文件。已不在本机或仅存在服务器上的附件、账号令牌不包含。',
    'The backup is a .zip package: todos (with planning and recurrence state), events, calendars, tags, spaces, reminders, todo templates, the trash, and attachment files still readable on this device. Attachments no longer on this device or only on the server, and account tokens, are not included.',
  );
  String get exportFailed => _t('导出失败，请重试。', 'Export failed. Try again.');
  String get importFailed =>
      _t('导入失败，请检查文件后重试。', 'Import failed. Check the file and try again.');
  String get restoreFailed => _t(
    '恢复失败，现有数据没有改变。',
    'Restore failed. Your current data was not changed.',
  );
  String get restoreInvalidFile =>
      _t('这个文件不是有效的 DaySpark 备份。', 'That file is not a valid DaySpark backup.');
  String exportedTo(String path) => _t('已导出到 $path', 'Exported to $path');
  String get nothingToExport => _t('没有可导出的日历。', 'There is nothing to export.');
  String get noCalendarToImport =>
      _t('请先创建一个日历再导入。', 'Create a calendar before importing.');
  String get chooseTargetCalendar => _t('选择目标日历', 'Choose a target calendar');
  String get previewTitle => _t('导入预览', 'Import preview');
  String get duplicates => _t('重复跳过', 'Duplicates skipped');
  String get failedRows => _t('无法读取', 'Unreadable rows');
  String get importedRows => _t('已导入', 'Imported');
  String get importConfirmNote => _t(
    '确认后才会写入任何数据。重复项会跳过，不会覆盖已有内容。',
    'Nothing is written until you confirm. Duplicates are skipped rather than overwritten.',
  );
  String get importResultTitle => _t('导入结果', 'Import result');
  String get restoreConfirmBody => _t(
    '将校验这个备份并恢复其中的空间、日历、待办、日程、标签、提醒、附件、待办模板与回收站。现有数据会保留并合并；已永久删除的回收站内容不会回来。',
    'This backup will be validated, then its spaces, calendars, todos, events, tags, reminders, attachments, todo templates and trash restored. Existing data is kept and merged; items already permanently deleted do not come back.',
  );
  String get restoreDone => _t('备份已恢复。', 'Backup restored.');
  String get restoreSignOutFirst => _t(
    '恢复前先断开同步，否则可能被服务器旧数据覆盖。',
    'Disconnect sync before restoring; otherwise older server data may overwrite what you restore.',
  );
  String get restoreSyncCheckFailed => _t(
    '无法确认当前同步状态，已取消恢复，请稍后重试。',
    'Could not verify sync status. Restore was cancelled; please try again.',
  );
  String get backupSummaryTitle => _t('备份内容', 'Backup contents');
  String get backupExportedAt => _t('导出于', 'Exported');
  String get remindersLabel => _t('提醒', 'Reminders');
  String get attachmentsLabel => _t('附件', 'Attachments');
  String get planningLabel => _t('计划执行', 'Planned blocks');
  String get unfinishedTodosLabel => _t('其中未完成', 'Unfinished');
  String get currentDataNote => _t(
    '当前数据只统计未删除的条目：待办包含子任务，回收站单列。导出的备份包含全部记录（含回收站条目）。',
    'Current data counts live records only: to-dos include subtasks, and the trash is listed separately. An exported backup contains every record, including trashed ones.',
  );
  String get backupTrashIncludedNote => _t(
    '待办与日程总数已包含回收站条目，回收站单独列出以便核对。',
    'The to-do and event totals already include trashed rows; the trash is listed separately for reference.',
  );
  String get templatesLabel => _t('待办模板', 'Todo templates');
  String get instancesLabel => _t('重复记录', 'Recurring instances');
  String get trashLabel => _t('回收站', 'Trash');
  String get olderPackageNote => _t(
    '这是较旧的备份格式，不包含计划执行与每次重复的状态。',
    'This is an older backup format; it does not carry planning or per-occurrence state.',
  );
  String get importFailureNote =>
      _t('以下内容无法读取：', 'These rows could not be read:');

  // --------------------------------------------------------- tabular import

  String get tabularTotalRows => _t('有效行', 'Valid rows');
  String get tabularAlreadyImported =>
      _t('上次已导入', 'Committed earlier');
  String get tabularPending => _t('本次将导入', 'To import now');
  String get tabularSubtasksCreated => _t('子任务', 'Subtasks');
  String get tabularCompleted => _t('这个文件已全部导入', 'This file is fully imported');
  String get tabularFileLabel => _t('文件', 'File');
  String get tabularFormatLabel => _t('格式', 'Format');
  String get tabularResumeNote => _t(
    '上次导入已提交前面的行，本次会从断点继续，不会重复创建。',
    'A previous run committed the rows before the breakpoint; this run continues from there without duplicates.',
  );
  String get tabularImportNote => _t(
    '支持 .xlsx、.xls、.csv（UTF-8/GBK），表头需含「标题」，可选日期、时间、提醒、优先级、标签、子任务。进度存本机，重复导入不会重复创建。',
    'Supports .xlsx, .xls and .csv (UTF-8/GBK). Header needs Title; Date, Time, Reminder, Priority, Tags and Subtasks are optional. Resumes locally without duplicates.',
  );
  String get tabularInvalidFile => _t(
    '无法读取这个表格：请确认文件是有效的 .xlsx、.xls 或 .csv，且表头包含「标题」列。',
    'Could not read this spreadsheet. Check that it is a valid .xlsx, .xls or .csv whose header includes a Title column.',
  );
  String tabularFailure(int row, String summary, TabularImportFailureReason reason) {
    final label = summary.isEmpty ? _t('第 $row 行', 'Row $row') : summary;
    final why = switch (reason) {
      TabularImportFailureReason.emptyTitle => _t('标题为空', 'Title is empty'),
      TabularImportFailureReason.badDate => _t('日期格式无法识别', 'Unrecognized date'),
      TabularImportFailureReason.badTime => _t('时间格式无法识别', 'Unrecognized time'),
      TabularImportFailureReason.timeWithoutDate =>
        _t('有具体时间但没有日期', 'Time given without a date'),
      TabularImportFailureReason.timeConflict =>
        _t('日期里的时刻与时间列冲突', 'Date time conflicts with the Time column'),
      TabularImportFailureReason.badPriority =>
        _t('优先级应为 0–3 或 低/中/高', 'Priority must be 0–3 or Low/Medium/High'),
      TabularImportFailureReason.badStatus =>
        _t('状态无法识别', 'Unrecognized status'),
      TabularImportFailureReason.badEffort =>
        _t('工作量应为正整数分钟数', 'Effort must be a positive number of minutes'),
      TabularImportFailureReason.badReminder =>
        _t('提醒应为 HH:mm 或提前量（如 15m、1h）', 'Reminder must be HH:mm or a lead time such as 15m or 1h'),
      TabularImportFailureReason.reminderWithoutDate =>
        _t('有提醒但没有日期', 'Reminder given without a date'),
    };
    return _t('第 $row 行 · $label：$why', 'Row $row · $label: $why');
  }

  // ----------------------------------------------------------- notifications

  String get notificationsTitle => _t('通知与响铃', 'Notifications & ringing');
  String get working => _t('正在处理', 'Working');
  String get notificationsIntro => _t(
    '管理本机通知权限与提醒响铃。',
    'Manage notification permission and reminder ringing on this device.',
  );
  String get platformCapability => _t('平台能力', 'Platform capability');
  String get notificationsAvailable =>
      _t('本机通知可用', 'Local notifications available');
  String get notificationsUnsupported =>
      _t('当前环境不支持本机通知', 'Local notifications are not available here');
  String get permissionLabel => _t('权限', 'Permission');
  String get permissionGranted => _t('已允许', 'Granted');
  String get permissionNotGranted =>
      _t('未允许（可在系统设置中开启）', 'Not allowed — enable it in system settings');
  String get permissionNotAsked => _t('尚未询问', 'Not asked yet');
  String get permissionUnsupported => _t('不可用', 'Unavailable');
  String get permissionSystemManaged => _t('由系统管理', 'Managed by the system');
  String get requestPermission =>
      _t('请求通知权限', 'Request notification permission');
  String get permissionAsked =>
      _t('已向系统请求通知权限。', 'The system permission prompt was requested.');
  String get permissionRationaleTitle =>
      _t('开启通知，提醒才会到达', 'Turn on notifications so reminders arrive');
  String get permissionRationaleBody => _t(
    '提醒到点时，DaySpark 通过系统通知告诉你哪件事要处理。只有允许通知后提醒才会送达，你也可以随时在系统设置里关闭。',
    'When a reminder is due, DaySpark uses a system notification to tell you what needs attention. Reminders are only delivered once notifications are allowed, and you can turn them off in system settings at any time.',
  );
  String get permissionRationaleAllow => _t('允许通知', 'Allow notifications');
  String get permissionDeniedGuide => _t(
    '通知权限已被拒绝，提醒不会送达。请在系统设置里为 DaySpark 打开通知；返回本页后权限状态会自动刷新。',
    'Notifications are denied, so reminders will not arrive. Turn on notifications for DaySpark in system settings; this page refreshes the permission state when you come back.',
  );
  String get openSystemSettings => _t('打开系统设置', 'Open system settings');
  String get openSystemSettingsUnsupported => _t(
    '当前平台无法直接打开系统设置，请手动在系统设置中开启通知。',
    'This platform cannot open system settings directly; turn on notifications manually in system settings.',
  );
  String get nextRingSection => _t('下一次响铃', 'Next ring');
  String get nextRingLabel => _t('下一次响铃', 'Next ring');
  String nextRingSummary(String nextAt, int count) => _t(
    '下一次 $nextAt，共 $count 个提醒',
    'Next $nextAt · $count reminder${count == 1 ? '' : 's'}',
  );
  String get nextRingHorizonLabel => _t('已排到', 'Scheduled through');
  String get nextRingNone => _t(
    '还没有排程的提醒：在待办或日程里添加一个未来的提醒。',
    'Nothing scheduled yet — add a future reminder to a to-do or event.',
  );
  String get nextRingLoading => _t('正在读取提醒排程…', 'Reading the reminder schedule…');
  String get nextRingUnsupported =>
      _t('当前环境不支持本地提醒。', 'Local reminders are not available here.');
  String get nextRingError =>
      _t('暂时无法读取提醒排程。', 'Could not read the reminder schedule.');
  String get reminderDiagnostics => _t('提醒诊断', 'Reminder diagnostics');
  String get diagnosticsTitle => _t('提醒诊断', 'Reminder diagnostics');
  String get diagnosticsIntro => _t(
    '对比应触发的提醒和系统当前排程，排查提醒不响的原因。',
    'Compare expected reminders with the system schedule to troubleshoot missed alerts.',
  );
  String get diagnosticsRefresh => _t('刷新', 'Refresh');
  String get diagnosticsPermission => _t('通知权限', 'Notification permission');
  String get diagnosticsDelivery => _t('送达状态', 'Delivery status');
  String get diagnosticsDeliveryOk => _t('正常', 'Ready');
  String get diagnosticsDeliveryInexact => _t(
    '可能延迟（未开启精确闹钟）',
    'May be delayed (exact alarms off)',
  );
  String get diagnosticsDeliveryBlockedPermission => _t(
    '无法提醒（通知权限未开启）',
    'Blocked (notifications disabled)',
  );
  String get diagnosticsDeliveryBlockedChannel => _t(
    '无法提醒（提醒渠道已关闭）',
    'Blocked (reminder channel off)',
  );
  String get diagnosticsDeliveryUnsupported =>
      _t('当前平台不支持', 'Unsupported on this platform');
  String get diagnosticsTimezone => _t('时区', 'Time zone');
  String diagnosticsTimezoneValue(String name, String offset) =>
      _t('$name（UTC$offset）', '$name (UTC$offset)');
  String get diagnosticsPlanner => _t('计划提醒', 'Planned reminders');
  String diagnosticsPlannerValue(int planned, String next) =>
      _t('计划 $planned 个提醒，下一次 $next', '$planned planned · next $next');
  String diagnosticsPlannerValueNone(int planned) =>
      _t('计划 $planned 个提醒，没有未来提醒', '$planned planned · none upcoming');
  String get diagnosticsHorizon => _t('已排到', 'Scheduled through');
  String get diagnosticsPending => _t('系统待触发', 'Scheduled on device');
  String diagnosticsPendingValue(int pending, int snoozes) =>
      _t('系统已排 $pending 条（含稍后提醒 $snoozes 条）', '$pending scheduled ($snoozes snoozed)');
  String get diagnosticsLastReconcile => _t('上次刷新排程', 'Last schedule refresh');
  String get diagnosticsLastNone =>
      _t('本次启动尚未刷新排程。', 'Schedule has not been refreshed in this session.');
  String diagnosticsLastValue(
    String at,
    int planned,
    int pending,
    String mode,
  ) => _t(
    '$at · 计划 $planned / 系统 $pending · $mode',
    '$at · planned $planned / device $pending · $mode',
  );
  String get diagnosticsModeDenied =>
      _t('权限被拒，普通通知已清空', 'denied — ordinary notifications cleared');
  String get diagnosticsModeAlarm =>
      _t('提醒响铃接管', 'reminder ringing takes over');
  String get diagnosticsModeNormal => _t('普通通知', 'ordinary notifications');
  String get diagnosticsLastError =>
      _t('上次刷新排程失败。', 'The last schedule refresh failed.');
  String get diagnosticsUnsupported => _t(
    '当前环境不支持本地提醒，无法刷新排程。',
    'Local reminders are not supported here, so there is no schedule to check.',
  );
  String get diagnosticsError =>
      _t('暂时无法读取诊断信息。', 'Could not read diagnostics.');
  String get systemAlarm => _t('提醒响铃', 'Reminder ringing');
  String get systemAlarmDesc => _t(
    '在提醒时刻用系统闹钟铃声响铃（不是独立闹钟）；关闭后只保留普通通知。',
    'Ring with the system alarm sound when a reminder fires (not a separate alarm clock); off keeps ordinary notifications only.',
  );
  String get alarmPermissionBlocked => _t(
    '通知权限未允许：普通通知不会送达，提醒响铃也可能被系统拦截。',
    'Notifications are not allowed: ordinary notifications will not arrive and system ringing may be blocked too.',
  );
  String get alarmNeedNotificationPermission => _t(
    '请先允许通知权限，否则提醒和提醒响铃都不会触发。',
    'Allow notifications first, or reminders and reminder ringing will not fire.',
  );
  String get alarmNeedExactPermission => _t(
    '请在系统设置里允许精确闹钟，否则提醒可能不准时。',
    'Allow exact alarms in system settings, or reminders may not fire on time.',
  );
  String get alarmStatusLabel => _t('排程状态', 'Scheduled');
  String get alarmNoneScheduled => _t(
    '还没有排程：先在待办或日程里添加一个未来的提醒。',
    'Nothing scheduled yet — add a future reminder to a to-do or event first.',
  );
  String alarmScheduled(int count, String nextAt) =>
      _t('已排程 $count 个，下一次 $nextAt', '$count scheduled, next $nextAt');
  String get alarmTestRing => _t('测试响铃（3 秒后）', 'Test ringing (in 3 seconds)');
  String get alarmTestRingTitle => _t('测试响铃', 'Test ringing');
  String get alarmTestRingBody =>
      _t('DaySpark 提醒响铃测试', 'DaySpark reminder ringing test');
  String get alarmTestRingScheduled => _t(
    '3 秒后响铃；可锁屏或切到后台验证。',
    'Will ring in 3 seconds — lock the screen or move to the background to verify.',
  );
  String get alarmTestRingUnsupported =>
      _t('当前环境无法测试响铃。', 'Ringing cannot be tested in this environment.');
  String get alarmTestRingFailed =>
      _t('测试响铃排程失败。', 'Could not schedule the test ringing.');
  String get alarmStopButton => _t('停止', 'Stop');
  String get exactAlarmTitle => _t('精确闹钟权限', 'Exact alarm permission');
  String get exactAlarmDesc => _t(
    'Android 12 及以上需要允许精确闹钟，提醒才能准时触发。',
    'Android 12+ needs exact alarms allowed for reminders to fire on time.',
  );
  String get notificationsPlatformDefault => _t(
    '当前平台没有额外的通知开关，提醒会按系统默认方式触达。',
    'This platform exposes no extra notification switch; reminders use the system default delivery.',
  );
  String get remindersSection => _t('提醒', 'Reminders');
  String get remindersNote => _t(
    '在编辑页点「提醒 → 添加提醒」手动添加提醒；新建时若已设置「新建默认提醒时间」，会自动带上该时间的提醒。需开启通知权限，需要响铃时再开「提醒响铃」。',
    'Add reminders manually in the editor via Reminder → Add reminder; new items also pick up a reminder at your default reminder time when one is set. Allow notifications above; turn on Reminder ringing to ring.',
  );
  String get notificationsPermissionNote => _t(
    '定时通知、稍后提醒与通知栏操作由系统提供，可用选项取决于当前设备。',
    'Scheduled notifications, snooze and notification actions are provided by the system; the options available depend on this device.',
  );

  // ------------------------------------------------------------------- trash

  String get trashTitle => _t('回收站', 'Trash');
  String get trashIntro => _t(
    '分待办与日程；恢复时若原日历已不存在，必须先选择有效日历。',
    'Todos and events are listed separately. If the original calendar is gone, pick a live one before restoring.',
  );
  String get trashRetention => _t('自动清理', 'Auto-clean');
  String get trashRetentionDesc => _t(
    '超过保留期的回收站条目会在启动或每日首次回到前台时永久删除。',
    'Items older than the retention period are permanently deleted at launch or on the first return to foreground each day.',
  );
  String trashRetentionDays(int days) => _t('$days 天', '${days}d');
  String get trashRetentionNever => _t('永不', 'Never');
  String get trashRetentionNote => _t(
    '自动清理与永久删除走同一条路径：会同步删除其他设备上的对应记录。',
    'Auto-clean uses the same path as permanent delete: matching records on other devices are removed too.',
  );
  String get trashEmptyTitle => _t('回收站是空的', 'Trash is empty');
  String get trashEmptyHint => _t(
    '删除的待办和日程会出现在这里，可恢复或永久删除。',
    'Deleted todos and events appear here, ready to restore or remove permanently.',
  );
  String get emptyTrash => _t('清空回收站', 'Empty trash');
  String confirmEmptyTrash(int count) => _t(
    '回收站里的 $count 项会被永久删除，不能撤销。',
    'All $count item${count == 1 ? '' : 's'} in the trash will be permanently removed. This cannot be undone.',
  );
  String get permanentDelete => _t('永久删除', 'Delete permanently');
  String confirmPermanentDelete(String title) => _t(
    '「$title」将从回收站彻底移除，不能撤销。',
    '“$title” will be permanently removed from the trash. This cannot be undone.',
  );
  String get restore => _t('恢复', 'Restore');
  String get restoreEvent => _t('恢复日程', 'Restore event');
  String get calendarGone => _t('原日历已删除', 'Original calendar deleted');
  String get chooseRestoreCalendar => _t(
    '原日历已不存在，恢复前请选择一个仍存在的日历。',
    'The original calendar no longer exists. Choose a live calendar before restoring.',
  );
  String get chooseCalendar => _t('选择日历', 'Choose a calendar');
  String get restoreAsIndependent =>
      _t('作为独立待办恢复', 'Restore as an independent todo');
  String get parentInTrash => _t(
    '这个子任务的父任务也在回收站。先恢复父任务，或把它作为独立待办恢复。',
    'This subtask’s parent is also in the trash. Restore the parent first, or restore this as an independent todo.',
  );
  String get parentGone => _t(
    '这个子任务的父任务已被永久删除。可以把它作为独立待办恢复。',
    'This subtask’s parent was permanently deleted. It can be restored as an independent todo.',
  );
  String deletedOn(String date) => _t('删除于 $date', 'Deleted $date');
  String restored(String title) => _t('已恢复「$title」', 'Restored “$title”');
  String permanentlyDeleted(String title) =>
      _t('已永久删除「$title」', 'Permanently deleted “$title”');
  String get trashEmptied => _t('回收站已清空', 'Trash emptied');

  String get undoAction => _t('撤销', 'Undo');
  String get undoDone => _t('已撤销', 'Undone');
  String undoFailed(String message) =>
      _t('撤销没有生效：$message', 'Undo did not take effect: $message');
  String get undoCannotLastCalendar =>
      _t('这是最后一个日历，不能撤销', 'This is the last calendar, so it cannot be undone.');
  String undoCannotDefaultCalendar(String name) => _t(
    '「$name」现在是默认日历；先换一个默认日历再撤销',
    '“$name” is now the default calendar. Set another default before undoing.',
  );
  String undoCannotUsedCalendar(String name) => _t(
    '「$name」里已经有内容；先移动或删除它们再撤销',
    '“$name” already holds records. Move or delete them before undoing.',
  );
  String undoCannotUsedTag(String name) => _t(
    '「$name」已经被对象使用；先解除引用再撤销',
    '“$name” is already in use. Detach it before undoing.',
  );
  String undoCannotDeleteWithContents(String name) => _t(
    '「$name」里已有内容，删除时一并移入了回收站；撤销会恢复一个不完整的日历，因此不再可用',
    '“$name” held records that went to the trash with it; undoing would restore an incomplete calendar, so it is no longer available.',
  );
  String undoRestoredIncomplete(String name) => _t(
    '「$name」恢复之后又有新的改动；撤销会丢掉这些内容，因此不再可用',
    '“$name” has new work since it was restored; undoing would discard it, so it is no longer available.',
  );
  String undoRestoreAgainDeleted(String name) => _t(
    '恢复之后「$name」已被再次删除；旧的撤销不再可用',
    '“$name” was deleted again after the restore, so the old undo is no longer available.',
  );

  // ------------------------------------------------------------------- about

  String get aboutTitle => _t('关于', 'About');
  String get aboutIntro =>
      _t('版本、链接与开源许可。', 'Version, links and open-source licences.');
  String get version => _t('版本', 'Version');
  String get versionUnavailable =>
      _t('版本信息不可用', 'Version information unavailable');
  String get checkUpdate => _t('检查更新', 'Check for updates');
  String get checkingUpdate => _t('正在检查…', 'Checking…');
  String get upToDate => _t('已是最新版本', 'You are up to date');
  String updateAvailable(String tag) =>
      _t('发现新版本 $tag', 'New version available: $tag');
  String get noReleases =>
      _t('还没有发布记录。', 'No releases have been published yet.');
  String get updateCheckFailed =>
      _t('检查更新失败，请稍后再试。', 'Could not check for updates. Try again later.');
  String get rateLimited =>
      _t('请求过于频繁，请稍后再试。', 'Too many requests. Try again later.');
  String get openReleasePage => _t('打开更新页面', 'Open release page');
  String get updateNote => _t(
    '检查更新会读取项目的公开发布记录。',
    'The update check reads the project’s published releases.',
  );
  String get linksSection => _t('链接', 'Links');
  String get github => _t('GitHub 仓库', 'GitHub repository');
  String get feedback => _t('反馈', 'Feedback');
  String get copyLink => _t('复制链接', 'Copy link');
  String get linkCopied => _t('链接已复制', 'Link copied');
  String get copyFailed =>
      _t('复制失败：剪贴板不可用。', 'Copy failed: the clipboard is unavailable.');
  String get openInBrowser => _t('在浏览器中打开', 'Open in browser');
  String get couldNotOpenLink => _t('无法打开这个链接。', 'Could not open that link.');
  String get licensesSection => _t('开源许可', 'Open-source licences');
  String get licensesNote => _t(
    'DaySpark 以 MIT 许可开源；Flutter 与 Dart 使用各自的 BSD 许可。',
    'DaySpark is open source under the MIT licence; Flutter and Dart ship under their respective BSD licences.',
  );
  String get viewLicenses => _t('查看许可列表', 'View licences');
  String get feedbackTitle => _t('反馈', 'Feedback');
  String get feedbackHint =>
      _t('写下你遇到的问题或建议…', 'Describe the problem or idea…');
  String get copyFeedback => _t('复制反馈内容', 'Copy feedback');
  String get submitOnGithub => _t('在 GitHub 上提交', 'Open a GitHub issue');
  String get feedbackCopied => _t('反馈内容已复制', 'Feedback copied');
  String get specNote => _t(
    'DaySpark 是一款本地优先的日程与待办应用。',
    'DaySpark is a local-first calendar and to-do app.',
  );

  // ----------------------------------------------------------------- account

  String get accountTitle => _t('同步', 'Sync');
  String get accountIntro => _t(
    '本地优先：不配置也能完整使用所有功能。可选择自托管 DaySpark 服务器、WebDAV 目录或 S3 兼容对象存储。WebDAV 与 S3 支持可选的端到端加密（AES-256-GCM）；自托管 Server 只是传输加密与你自己的服务器存储，不是端到端加密。',
    'Local first: every feature works without sync. Choose a self-hosted DaySpark server, a WebDAV folder or S3-compatible object storage. WebDAV and S3 support optional end-to-end encryption (AES-256-GCM); a self-hosted Server is transport encryption on storage you run, not end-to-end encryption.',
  );

  // ----------------------------------------------------------------- sources

  String get syncSourceTitle => _t('同步源', 'Sync source');
  String get syncSourceNote => _t(
    '切换同步源会重置本机同步游标与差异快照，并把本机现存记录排入队列上传到新位置；本机内容不会删除。',
    'Switching resets local sync cursors and diff snapshots, and queues existing records for upload to the new destination. Local content is not deleted.',
  );
  String get switchSourceConfirmTitle => _t('切换同步源？', 'Switch sync source?');
  String get switchSourceConfirmBody => _t(
    '切换会重置本机同步游标与差异快照，并把本机现存记录重新排入队列上传到新的同步源；本机数据不会被删除，已配置的凭据也会保留。',
    'Switching resets local sync cursors and diff snapshots, then re-queues existing records to upload to the new source. Local data is not deleted, and saved credentials are kept.',
  );
  String get switchSourceConfirmAction => _t('切换', 'Switch');
  String get sourceServerTitle => _t('自托管 Server', 'Self-hosted Server');
  String get sourceServerSubtitle => _t(
    '登录你运行的 DaySpark 服务端',
    'Sign in to the DaySpark server you run',
  );
  String get sourceWebDavTitle => _t('WebDAV', 'WebDAV');
  String get sourceWebDavSubtitle => _t(
    '在你自己拥有的网盘或目录里同步一个文件',
    'Sync one document on a drive or folder you own',
  );
  String get sourceS3Title => _t('S3 兼容存储', 'S3-compatible');
  String get sourceS3Subtitle => _t(
    '使用 AWS S3、Cloudflare R2、MinIO 等兼容存储桶',
    'Sync one object in AWS S3, Cloudflare R2, MinIO or compatible storage',
  );

  String get webDavAddress => _t('WebDAV 地址', 'WebDAV address');
  String get webDavAddressHint =>
      _t('https://dav.example.com', 'https://dav.example.com');
  String get webDavPath => _t('文档路径', 'Document path');
  String get webDavPathHint => '/dayspark/state.json';
  String get webDavUsername => _t('用户名', 'Username');
  String get webDavUsernameHint => _t('可留空', 'Optional');
  String get webDavPassword => _t('密码', 'Password');
  String get webDavPasswordHint => _t('可留空', 'Optional');
  String get webDavPassphrase => _t('加密口令', 'Encryption passphrase');
  String get webDavPassphraseHint => _t(
    '可选：口令或 base64:/hex: 32 字节密钥',
    'Optional: passphrase or base64:/hex: 32-byte key',
  );
  String get webDavEncryptionLabel => _t('端到端加密', 'End-to-end encryption');
  String get webDavEncryptionOn => _t('已启用（AES-256-GCM）', 'On (AES-256-GCM)');
  String get webDavEncryptionOff => _t('未启用', 'Off');
  String get webDavTestConnection => _t('测试连接', 'Test connection');
  String get webDavTestOkEmpty => _t(
    '连接成功，远端尚无同步文件（首次同步时创建）。',
    'Connected. No remote sync document yet; it will be created on first sync.',
  );
  String get webDavTestOkPlain => _t(
    '连接成功，已找到明文同步文件。',
    'Connected. Found an unencrypted sync document.',
  );
  String get webDavTestOkEncrypted => _t(
    '连接成功，已找到加密同步文件。',
    'Connected. Found an encrypted sync document.',
  );
  String get webDavClear => _t('清除 WebDAV 配置', 'Clear WebDAV settings');
  String get webDavClearTitle =>
      _t('清除 WebDAV 配置？', 'Clear WebDAV settings?');
  String get webDavClearBody => _t(
    '仅清除本机保存的 WebDAV 地址、凭据、加密口令与同步状态，本地数据与远端文件均保留。',
    'Clears the saved WebDAV address, credentials, passphrase and sync state on this device. Local data and the remote document are kept.',
  );
  String get webDavCleared => _t('WebDAV 配置已清除', 'WebDAV settings cleared');
  String get webDavSaved => _t('WebDAV 设置已保存', 'WebDAV settings saved');
  String get webDavInvalidAddress => _t(
    '地址需要是完整的 http(s) URL。',
    'The address must be a complete http(s) URL.',
  );
  String get webDavInvalidPath =>
      _t('文档路径需要以 / 开头。', 'The document path must start with /.');
  String get webDavTarget => _t('同步文件', 'Sync document');
  String get webDavNoEtag => _t(
    '这个服务不支持版本校验，无法安全写入，请更换其他 WebDAV 服务。',
    'This server does not support version checks for safe writes. Use a compatible WebDAV server.',
  );
  String get webDavFolderFailed => _t(
    '无法创建同步目录，请检查地址与权限。',
    'Could not create the sync folder. Check the address and permissions.',
  );
  String get webDavUnauthorized => _t(
    'WebDAV 拒绝了这个用户名或密码。',
    'WebDAV rejected that username or password.',
  );
  String get webDavDecryptFailed => _t(
    '无法解密远端文档，请核对加密口令或 32 字节密钥；远端文件未被覆盖。',
    'Could not decrypt the remote document. Check your passphrase or 32-byte key; the remote file was not overwritten.',
  );
  String get webDavEncryptedNeedsSecret => _t(
    '远端文档已加密，请先输入加密口令或 32 字节密钥；远端文件未被覆盖。',
    'The remote document is encrypted. Enter your passphrase or 32-byte key first; the remote file was not overwritten.',
  );
  String get webDavSyncFailed => _t(
    '同步失败，请检查地址、网络与服务端。',
    'Sync failed. Check the address, network and server.',
  );
  String get webDavSecurityNote => _t(
    '用户名保存在本机应用设置中；密码与加密口令仅保存在系统安全存储中，不写入业务数据、云端文档、日志或仓库。',
    'The username is stored in this app’s settings on this device; the password and encryption passphrase stay in platform secure storage and are never written to business data, the cloud document, logs or the repository.',
  );
  String get webDavScopeNote => _t(
    '端到端加密（AES-256-GCM）仅适用于 WebDAV 与 S3 兼容对象存储；自托管 Server 的数据由你的服务器保存，不做端到端加密。',
    'End-to-end encryption (AES-256-GCM) applies to WebDAV and S3-compatible storage only; a self-hosted Server stores your data on your server without end-to-end encryption.',
  );

  String get s3Endpoint => _t('Endpoint 地址', 'Endpoint');
  String get s3EndpointHint =>
      _t('https://s3.example.com', 'https://s3.example.com');
  String get s3Region => _t('区域（Region）', 'Region');
  String get s3RegionHint => 'us-east-1';
  String get s3Bucket => _t('存储桶（Bucket）', 'Bucket');
  String get s3BucketHint => _t('my-dayspark-bucket', 'my-dayspark-bucket');
  String get s3PathPrefix => _t('路径前缀', 'Path prefix');
  String get s3PathPrefixHint => _t('可选，如 apps/notes', 'Optional, e.g. apps/notes');
  String get s3ForcePathStyle =>
      _t('使用路径样式访问（高级）', 'Path-style addressing (advanced)');
  String get s3ForcePathStyleDesc => _t(
    '开启：endpoint/bucket/key（兼容 MinIO 与多数自建网关）；关闭：bucket.endpoint/key（虚拟主机样式）。',
    'On: endpoint/bucket/key (MinIO and most custom gateways). Off: bucket.endpoint/key (virtual-hosted style).',
  );
  String get s3AccessKey => _t('Access Key', 'Access key');
  String get s3AccessKeyHint => _t('必填', 'Required');
  String get s3SecretKey => _t('Secret Key', 'Secret key');
  String get s3SecretKeyHint => _t('必填', 'Required');
  String get s3Clear => _t('清除 S3 配置', 'Clear S3 settings');
  String get s3ClearTitle => _t('清除 S3 配置？', 'Clear S3 settings?');
  String get s3ClearBody => _t(
    '仅清除本机保存的 S3 配置、密钥、加密口令与同步状态，本地数据与远端对象均保留。',
    'Clears the saved S3 endpoint, credentials, passphrase and sync state on this device. Local data and the remote object are kept.',
  );
  String get s3Cleared => _t('S3 配置已清除', 'S3 settings cleared');
  String get s3Saved => _t('S3 设置已保存', 'S3 settings saved');
  String get s3InvalidEndpoint => _t(
    'Endpoint 需要是完整的 http(s) URL。',
    'The endpoint must be a complete http(s) URL.',
  );
  String get s3MissingRequired => _t(
    '请填写 Bucket、Access Key 与 Secret Key。',
    'Enter a bucket, access key and secret key.',
  );
  String get s3BucketNotFound => _t(
    '找不到这个 Bucket，请检查名称、Endpoint 与区域。',
    'Bucket not found. Check the bucket name, endpoint and region.',
  );
  String get s3Unauthorized => _t(
    'S3 拒绝了访问凭据或权限不足。',
    'S3 rejected the credentials or denied access.',
  );
  String get s3NoEtag => _t(
    '这个 S3 服务不支持版本校验，无法安全写入。',
    'This S3 server does not support version checks for safe writes.',
  );
  String get s3SecurityNote => _t(
    'Access Key、Secret Key 与加密口令仅保存在系统安全存储中，不写入业务数据、云端对象、日志或仓库。',
    'Access keys, secret keys and the encryption passphrase stay in platform secure storage and are never written to business data, the cloud object, logs or the repository.',
  );
  String get s3ConditionalNote => _t(
    '写入前会自动校验远端版本，避免多设备同时修改时相互覆盖。',
    'Remote versions are checked automatically before writing to prevent devices from overwriting each other.',
  );
  String get serverUrl => _t('服务器', 'Server');
  String get serverUrlHint =>
      _t('https://sync.example.com', 'https://sync.example.com');
  String get email => _t('邮箱', 'Email');
  String get emailHint => _t(
    '仅作该服务器登录标识，不会发送验证邮件',
    'Only a sign-in name for this server; no verification email is sent',
  );
  String get password => _t('密码', 'Password');
  String get passwordHint => _t('至少 8 位', 'At least 8 characters');
  String get login => _t('登录', 'Sign in');
  String get register => _t('在此服务器创建用户', 'Create server user');
  String get registrationDisabled => _t(
    '该服务器已关闭开放注册，请联系管理员或改用已有账号登录。',
    'This server has closed open registration. Contact the administrator or sign in with an existing account.',
  );
  String get logout => _t('退出登录', 'Sign out');
  String get signInAgain => _t('重新登录', 'Sign in again');
  String get confirmLogoutTitle => _t('退出登录？', 'Sign out?');
  String get confirmLogoutBody => _t(
    '本地数据会保留，但设备间同步会停止，直到再次登录。',
    'Local data is kept, but syncing stops until you sign in again.',
  );
  String get reauthBody => _t(
    '当前凭据已失效。重新登录会保留本机数据与待同步的改动，并从断点继续。',
    'The current credential is no longer valid. Signing in again keeps local data and pending changes, then resumes from where it stopped.',
  );
  String get syncStatusLabel => _t('同步状态', 'Sync status');
  String get lastSyncLabel => _t('上次同步', 'Last sync');
  String get neverSynced => _t('从未同步', 'Never');
  String get syncNow => _t('立即同步', 'Sync now');
  String get serverLabel => _t('服务器', 'Server');
  String get changeServer => _t('更改', 'Change');
  String get changeServerTitle => _t('服务器地址', 'Server address');
  String get changeServerBody => _t(
    '切换服务器后需要重新登录。用新服务器登录时会按新身份重置同步：清空本机待发同步队列与同步游标；本机已有记录保留，旧服务器上的记录不会自动删除。',
    'Changing the server requires signing in again. Signing in to the new server resets sync for the new identity: the pending sync queue and sync cursors on this device are cleared. Local records are kept, and records on the old server are not deleted automatically.',
  );
  String get devices => _t('已连接设备', 'Connected devices');
  String get devicesEmpty => _t('还没有已连接设备。', 'No connected devices yet.');
  String get deviceUnknown => _t('未知设备', 'Unknown device');
  String get devicesLoadFailed =>
      _t('设备列表加载失败。', 'Could not load the device list.');
  String deviceLastSeen(String time) => _t('最近活跃 $time', 'Last active $time');
  String get accountLoadFailed =>
      _t('账号状态加载失败。', 'Could not load the account state.');
  String get localOnlyNote => _t(
    '本地优先：不登录也能完整使用所有功能，只是不会同步到其他设备。',
    'Local first: every feature works without an account; nothing is synced to other devices until you sign in.',
  );
  String get accountSignInNote => _t(
    '这里连接的是你自己搭建的 DaySpark 服务器，数据保存在你的自托管服务端。切换到其他服务器或账号并重新登录时，本机待发同步队列与同步游标会按新身份重置；本机已有记录保留，旧服务器或旧账号上的记录不会自动删除。',
    'This connects to your own DaySpark server, where your data is stored. Signing in to a different server or account resets the pending sync queue and sync cursors on this device for the new identity; local records are kept, and records on the old server or account are not deleted automatically.',
  );
  String get invalidUrl => _t(
    '服务器地址需要是完整的 http(s) 地址。',
    'The server address must be a complete http(s) URL.',
  );
  String get invalidEmail => _t('邮箱格式不对。', 'That email address is not valid.');
  String get passwordRequired => _t('请输入密码。', 'Enter a password.');
  String get passwordTooShort =>
      _t('注册密码至少 8 位。', 'Registration needs at least 8 characters.');
  String get emailExists =>
      _t('这个邮箱已经注册过了。', 'That email is already registered.');
  String get invalidCredentials =>
      _t('邮箱或密码不对。', 'The email or password is incorrect.');
  String get rateLimitedError => _t(
    '请求过于频繁，请稍后再试。',
    'Too many requests. Try again later.',
  );
  String get serverError => _t(
    '服务器返回了错误，请稍后再试。',
    'The server returned an error. Try again later.',
  );
  String get authFailed => _t(
    '连接失败，请检查服务器和网络。',
    'Could not connect. Check the server and your network.',
  );
  String get syncOfflinePending =>
      _t('离线，本地改动待同步', 'Offline · local changes waiting');
  String get syncActionRequired =>
      _t('需要你处理：重新登录', 'Action required: sign in again');
  String get syncSyncing => _t('同步中', 'Syncing');
  String get syncPhaseError => _t('同步出错', 'Sync error');
  String get syncSynced => _t('已同步', 'Synced');
  String get syncNotSynced => _t('尚未同步', 'Not synced yet');
  String get syncActionRejected =>
      _t('部分改动被服务器拒绝', 'Some changes were rejected by the server');

  // ---------------------------------------------------------------------- AI

  String get aiTitle => _t('AI 助手', 'AI assistant');
  String get aiIntro => _t(
    '连接一个 OpenAI 兼容的 Chat Completions 接口。密钥加密保存在本机系统安全存储中，发起请求时作为鉴权头发送到你配置的接口地址。',
    'Connect an OpenAI-compatible Chat Completions endpoint. The key is kept in this device’s secure storage and is sent as an Authorization header to the endpoint you configure when a request is made.',
  );
  String get enableAi => _t('启用 AI 助手', 'Enable AI assistant');
  String get aiConfigDisabledNote => _t(
    '总开关已关闭：仍然可以编辑并保存接口配置，但保存不会自动开启总开关。',
    'The switch above is off: you can still edit and save the endpoint, but saving will not turn the switch on.',
  );
  String get aiToggleScope => _t(
    '控制范围：在线生成与在线对话（云端模型）',
    'Scope: online generation & online chat (cloud model)',
  );
  String get aiConfigTitle => _t('接口与模型', 'Endpoint & model');
  String get providerLabel => _t('提供方', 'Provider');
  String get customProvider => _t('自定义接口', 'Custom endpoint');
  String get chooseProvider => _t('选择提供方', 'Choose a provider');
  String get detectModels => _t('检测模型', 'Detect models');
  String get detecting => _t('检测中…', 'Detecting…');
  String get detectFailed => _t(
    '无法读取模型列表，请检查地址与密钥，或手动填写模型。',
    'Could not read the model list. Check the endpoint and key, or type a model.',
  );
  String get detectNeedsKey =>
      _t('检测模型需要先填写 API Key。', 'Detecting models needs an API key first.');
  String get detectedModels => _t('可用模型', 'Available models');
  String get noModelsFound => _t(
    '该接口没有返回模型列表，请手动填写。',
    'The endpoint returned no models; type one manually.',
  );
  String modelSelected(String model) => _t('已选择 $model', 'Selected $model');
  String get baseUrl => _t('Base URL', 'Base URL');
  String get apiKey => _t('API Key', 'API key');
  String get model => _t('模型', 'Model');
  String get saveConfig => _t('保存配置', 'Save configuration');
  String get clearConfig => _t('清除配置', 'Clear configuration');
  String get configSaved => _t('AI 配置已保存', 'AI configuration saved');
  String get configCleared => _t('AI 配置已清除', 'AI configuration cleared');
  String get configSaveFailed => _t('保存失败，请重试。', 'Could not save. Try again.');
  String get apiKeyRequired => _t('请填写 API Key。', 'Enter an API key.');
  String currentConfig(String baseUrl, String model) =>
      _t('当前：$baseUrl · $model', 'Current: $baseUrl · $model');
  String get aiConfigNote => _t(
    'API 密钥加密保存在本机系统安全存储中，不写入业务数据或日志；发起 AI 请求时会作为鉴权头发送至你配置的接口地址。清除配置会同时删除密钥、地址与模型。',
    'The API key is kept in this device’s secure storage and never written to business data or logs; when an AI request is made it is sent as an Authorization header to the endpoint you configured. Clearing the configuration removes the key, endpoint and model together.',
  );
  String get aiToggleNote => _t(
    '本地规则提案始终可用；关闭只停用云端生成与在线对话。保存或清除接口配置不会改变上方总开关。',
    'Local rule proposals always work; turning this off stops cloud generation and chat only. Saving or clearing the endpoint configuration never changes the switch above.',
  );

  // ------------------------------------------------------------------ spaces

  String get spacesTitle => _t('空间', 'Spaces');
  String get spacesIntro => _t(
    '空间决定任务和 Agent 对话的归属。日常与共享收件箱是内置空间；项目空间可以在这里创建、改名和删除。',
    'Spaces decide where tasks and agent sessions belong. Personal and the shared inbox are built in; create, rename and delete project spaces here.',
  );
  String get mySpaces => _t('我的空间', 'My spaces');
  String get newSpace => _t('新建项目空间', 'New project space');
  String get editSpace => _t('编辑项目空间', 'Edit project space');
  String get spaceName => _t('名称', 'Name');
  String get spaceNameHint => _t('例如 DaySpark', 'e.g. DaySpark');
  String get spaceSlug => _t('标识', 'Slug');
  String get spaceSlugHint => _t(
    'Agent 使用的英文标识，例如 dayspark；留空自动生成',
    'ASCII id agents use, e.g. dayspark; leave blank to generate',
  );
  String get spaceDescription => _t('说明（可选）', 'Description (optional)');
  String get spaceDescriptionHint =>
      _t('这个空间放什么任务？', 'What tasks belong here?');
  String get spaceBuiltIn => _t('内置', 'Built in');
  String get spaceBuiltInNote => _t(
    '内置空间不能改名或删除。日常是未指定时的默认空间。每条待办只属于一个空间，按空间筛选时只显示精确属于该空间的待办。共享收件箱是给 Agent 会话的显式共享空间：Agent 默认读取会话空间加共享收件箱。',
    'Built-in spaces cannot be renamed or deleted. Personal is the default when nothing is specified. Each to-do belongs to exactly one space, and filtering by a space shows only to-dos in that space. The shared inbox is an explicit space for agent sessions: agents read their session space plus the shared inbox by default.',
  );
  String get spaceAgentsNote => _t(
    'Agent 只能在已有空间中读写任务，不能创建、改名、删除空间，也不能把任务移动到其他空间；这些只能在应用里完成。',
    'Agents can read and write tasks in existing spaces, but cannot create, rename or delete spaces or move tasks between them; do that here in the app.',
  );
  String get spaceNameRequired => _t('请输入空间名称。', 'Enter a space name.');
  String get spaceNameTooLong =>
      _t('名称最长 50 个字符。', 'Names are at most 50 characters.');
  String get spaceSlugInvalid => _t(
    '标识只能包含字母、数字、点、下划线和连字符。',
    'Slug may only contain letters, digits, dot, underscore and hyphen.',
  );
  String get spaceSlugReserved => _t(
    'personal 和 shared 是内置标识，不能使用。',
    'personal and shared are reserved built-in slugs.',
  );
  String get spaceSlugTaken => _t('这个标识已被使用。', 'That slug is already in use.');
  String get duplicateSpaceName =>
      _t('已有同名空间。', 'A space with that name already exists.');
  String spaceCreated(String name) =>
      _t('已创建空间「$name」', 'Created space “$name”');
  String spaceUpdated(String name) =>
      _t('已更新空间「$name」', 'Updated space “$name”');
  String spaceDeleted(String name) =>
      _t('已删除空间「$name」', 'Deleted space “$name”');
  String spaceDeleteBody(String name) => _t(
    '删除「$name」后，里面的任务会移回日常空间。',
    'Deleting “$name” moves its tasks back to the personal space.',
  );
  String get spaceSlugLabel => _t('标识', 'Slug');
  String spaceTaskCount(int count) =>
      _t('$count 个开放任务', '$count open task${count == 1 ? '' : 's'}');
  String get spacePersonalName => _t('日常', 'Personal');
  String get spaceSharedName => _t('共享收件箱', 'Shared inbox');
  String get spacePersonalDesc => _t('个人和日常任务', 'Personal and daily tasks');
  String get spaceSharedDesc => _t(
    'Agent 会话默认可见的共享收件箱',
    'Shared inbox visible to every agent session by default',
  );

  // ---------------------------------------------------------------- trash
  String get trashSearchHint => _t('搜索回收站…', 'Search trash…');
  String get trashClearSearch => _t('清除搜索', 'Clear search');
  String get trashFilterAll => _t('全部', 'All');
  String get trashFilterTodos => _t('待办', 'To-dos');
  String get trashFilterEvents => _t('日程', 'Events');
  String get trashSelect => _t('多选', 'Select');
  String get trashDoneSelecting => _t('完成', 'Done');
  String get trashSelectAll => _t('全选', 'Select all');
  String get trashDeselectAll => _t('取消全选', 'Deselect all');
  String trashSelectedCount(int n) => _t('已选 $n 项', '$n selected');
  String get trashBatchRestore => _t('恢复所选', 'Restore selected');
  String get trashBatchDelete => _t('删除所选', 'Delete selected');
  String trashBatchRestoreDone(int n) => _t('已恢复 $n 项', 'Restored $n items');
  String trashBatchRestoreWithSkipped(int restored, int skipped) => _t(
    '已恢复 $restored 项，跳过 $skipped 项（需单独处理）',
    'Restored $restored items, skipped $skipped (restore individually)',
  );
  String get trashBatchDeleteTitle => _t('永久删除所选条目', 'Delete selected items');
  String trashBatchDeleteBody(int n) => _t(
    '确定要永久删除所选的 $n 项吗？此操作无法撤销，并会同步从多端删除。',
    'Permanently delete $n selected items? This cannot be undone and removes them across synced devices.',
  );
  String trashBatchDeleteDone(int n) =>
      _t('已永久删除 $n 项', 'Permanently deleted $n items');
  String get trashRetentionConfirmTitle =>
      _t('缩短自动清理周期', 'Shorten auto-clean period');
  String trashRetentionConfirmBody(int days, int count) => _t(
    '缩短为 $days 天后，将立即永久删除 $count 条已过期记录。此操作无法撤销，并会同步从多端删除。是否继续？',
    'Changing auto-clean to $days days will immediately and permanently delete $count expired items. This cannot be undone and removes them across synced devices. Continue?',
  );
  String get trashRetentionConfirmAction => _t('确认并清理', 'Confirm & clean');
  String get trashNoMatchTitle => _t('没有匹配的条目', 'No matching items');
  String get trashNoMatchBody => _t(
    '试试更换关键词或切换类型筛选。',
    'Try another keyword or switch the type filter.',
  );

  // ---------------------------------------------------------------- helpers

  /// A language-neutral numeric date, so both locales read the same value.
  String shortDate(DateTime value) =>
      '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

  /// A language-neutral numeric timestamp for sync and device rows.
  String shortDateTime(DateTime value) =>
      '${shortDate(value)} ${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';
}
