import 'package:dayspark_contracts/dayspark_contracts.dart';

import 'r9_locale.dart';

/// Label for a to-do's AI autonomy judgement (`R9.1 §53`). Unknown or null
/// values read as "not judged".
String r9AutonomyLabel(bool zh, String? value) {
  if (value == aiAutonomyAutonomous) return zh ? 'AI 可自主' : 'AI can do it';
  if (value == aiAutonomyHumanRequired) return zh ? '需人类参与' : 'Needs human';
  return zh ? '未判定' : 'Not judged';
}

/// Chinese/English copy for the R9 presentation layer.
///
/// The frozen prototype supplies the Chinese wording; the English column is a
/// faithful product translation, not a new voice. Keep both columns together so
/// a missing translation is visible at the definition site. Interpolated copy is
/// a method, everything else is a getter.
class R9Strings {
  const R9Strings();

  bool get zh => R9Locale.isZh;

  // ── Shared vocabulary ────────────────────────────────────────────────────
  String get today => zh ? '今天' : 'Today';
  String get tomorrow => zh ? '明天' : 'Tomorrow';
  String get yesterday => zh ? '昨天' : 'Yesterday';
  String get todo => zh ? '待办' : 'To-dos';
  String get event => zh ? '日程' : 'Events';
  String get calendar => zh ? '日历' : 'Calendar';
  String get calendars => zh ? '日历' : 'Calendars';
  String get tags => zh ? '标签' : 'Tags';
  String get search => zh ? '搜索' : 'Search';
  String get settings => zh ? '设置' : 'Settings';
  String get me => zh ? '我的' : 'Me';
  String get all => zh ? '全部' : 'All';
  String get allSpaces => zh ? '全部空间' : 'All spaces';
  String get spacePersonal => zh ? '日常' : 'Personal';
  String get spaceShared => zh ? '共享收件箱' : 'Shared inbox';
  String get none => zh ? '无' : 'None';
  String get cancel => zh ? '取消' : 'Cancel';
  String get back => zh ? '返回' : 'Back';
  String get close => zh ? '关闭' : 'Close';
  String get delete => zh ? '删除' : 'Delete';
  String get save => zh ? '保存' : 'Save';
  String get retry => zh ? '重试' : 'Retry';
  String get clear => zh ? '清除' : 'Clear';
  String get undo => zh ? '撤销' : 'Undo';
  String get apply => zh ? '应用' : 'Apply';
  String get more => zh ? '更多' : 'More';
  String get openDetail => zh ? '打开详情' : 'Open details';
  String get arrangeToTime => zh ? '安排到时间' : 'Schedule a time';
  String get moveToTrash => zh ? '移到回收站' : 'Move to trash';
  String get reorderHandle => zh ? '拖动调整顺序' : 'Drag to reorder';
  String get pinToTop => zh ? '置顶' : 'Pin to top';
  String get pinToBottom => zh ? '置底' : 'Pin to bottom';
  String get unpin => zh ? '取消置顶/置底' : 'Unpin';
  String get pinnedToTop => zh ? '已置顶' : 'Pinned to top';
  String get pinnedToBottom => zh ? '已置底' : 'Pinned to bottom';
  String get unpinned => zh ? '已取消置顶/置底' : 'Unpinned';
  String get pinFailed => zh ? '置顶失败，请重试' : 'Could not pin; try again';
  String get reorderFailed =>
      zh ? '排序保存失败，请重试' : 'Could not save the order; try again';
  String get skipThisOccurrence => zh ? '跳过本次' : 'Skip this occurrence';
  String get deleteWholeSeries => zh ? '删除整个系列' : 'Delete whole series';
  String get skipFailed => zh ? '跳过失败，请重试' : 'Could not skip. Try again.';
  String get overdueNoTimeline => zh ? '逾期 · 不占时间轴' : 'Overdue · off timeline';
  String get dueNoTimeline => zh ? '截止 · 不占时间轴' : 'Due · off timeline';
  String get addTodoOrEvent => zh ? '记一件事……' : 'Jot something down…';
  String get addEventOrTodo => zh ? '记一件事……' : 'Jot something down…';
  String get defaultCreatesEvent => zh ? '默认创建日程' : 'Creates an event';
  String complete(String summary) => zh ? '完成 $summary' : 'Complete $summary';
  String uncomplete(String summary) =>
      zh ? '取消完成 $summary' : 'Mark $summary incomplete';
  String get notes => zh ? '备注' : 'Notes';
  String get allDay => zh ? '全天' : 'All day';
  String allDayRange(String start, String end) =>
      zh ? '$start 全天 – $end' : '$start all day – $end';
  String get plan => zh ? '计划' : 'Plan';
  String get series => zh ? '系列' : 'Series';
  String get date => zh ? '日期' : 'Date';
  String get start => zh ? '开始' : 'Start';
  String get end => zh ? '结束' : 'End';
  String get duration => zh ? '时长' : 'Duration';
  String get priority => zh ? '优先级' : 'Priority';
  String get noPriority => zh ? '无优先级' : 'No priority';
  String get low => zh ? '低' : 'Low';
  String get medium => zh ? '中' : 'Medium';
  String get high => zh ? '高' : 'High';
  String get completed => zh ? '已完成' : 'Done';
  String get overdue => zh ? '逾期' : 'Overdue';

  /// today.js `groupHead('overdue', '已逾期', …)` and mobile.js `.m-h` name
  /// Today's group “已逾期”; the Todo page's groups say “逾期”.
  String get overduePast => zh ? '已逾期' : 'Overdue';
  String get dueToday => zh ? '今天截止' : 'Due today';
  String get noDue => zh ? '无截止' : 'No deadline';
  String get unplanned => zh ? '未安排' : 'Unscheduled';
  String get allTodos => zh ? '全部' : 'All';
  String get due => zh ? '截止' : 'Due';
  String get filter => zh ? '筛选' : 'Filter';
  String get toSchedule => zh ? '安排未完成' : 'Plan unscheduled';
  String unplannedCount(int count) => zh ? '未安排 $count' : 'Unscheduled $count';

  /// Phone Todo entry into the 待安排 planning sheet.
  String planningEntry(int count) => zh ? '待安排 $count 项' : '$count to schedule';
  String get backToToday => zh ? '回今天' : 'Back to today';
  String get prevWeek => zh ? '上一周' : 'Previous week';
  String get nextWeek => zh ? '下一周' : 'Next week';
  String get jumpToDate => zh ? '选择日期' : 'Choose date';
  String get filtered => zh ? '已筛选' : 'Filtered';
  String get createTodo => zh ? '创建待办' : 'New to-do';
  String get localOnly => zh ? '仅本机' : 'On this device';
  String get synced => zh ? '已同步' : 'Synced';
  String get syncing => zh ? '同步中' : 'Syncing';
  String get syncFailed => zh ? '同步失败' : 'Sync failed';
  String get syncWaiting => zh ? '等待同步' : 'Waiting to sync';
  String get syncOffline => zh ? '离线，等待同步' : 'Offline — waiting to sync';
  String get syncAuthRequired => zh ? '需要重新登录' : 'Sign in again';
  String get syncRejected => zh ? '部分更改未被接受' : 'Some changes were rejected';
  String get newShortcut => zh ? '按 N 新建' : 'Press N to create';
  String get toggleTheme => zh ? '切换深浅主题' : 'Toggle light / dark';
  String get aiAssistant => zh ? 'AI 助手' : 'AI assistant';
  String get accountAndSync => zh ? '同步' : 'Sync';
  String get accountMenu => zh ? '账号与更多' : 'Account and more';
  String minutes(int value) => zh ? '$value 分钟' : '$value min';
  String overdueDays(int days) => zh ? '逾期 $days 天' : 'Overdue $days d';
  String rolloverTitle(int count) =>
      zh ? '有 $count 项昨日未完成' : '$count unfinished from earlier days';
  String get rolloverBody => zh
      ? '可把截止日改到今天并置顶；重复待办请在「已遗漏」中补做本次。'
      : 'Move their deadline to today and pin them; make up recurring ones from Missed.';
  String get rolloverMoveAll => zh ? '全部移至今天' : 'Move all to today';
  String get rolloverChoose => zh ? '选择' : 'Choose';
  String get rolloverDismiss => zh ? '今天不再提示' : 'Do not ask again today';
  String get rolloverDialogTitle => zh ? '移至今天' : 'Move to today';
  String rolloverMoveSelected(int count) =>
      zh ? '移至今天（$count）' : 'Move to today ($count)';
  String rolloverMoved(int count) =>
      zh ? '已移至今天 $count 项' : '$count moved to today';
  String get untitled => zh ? '未命名待办' : 'Untitled to-do';
  String get rolloverFailed => zh ? '移动失败，请重试' : 'Could not move; try again';
  String nowAt(String clock) => zh ? '现在 $clock' : 'Now $clock';
  String openItems(int count) => zh ? '$count 项未完成' : '$count open';
  String get includeSubtasks => zh ? '包含子任务' : 'Include subtasks';
  String get onlyTopLevel => zh ? '仅顶层' : 'Top level only';
  String openItemsTopLevel(int count) =>
      zh ? '$count 项顶层未完成' : '$count top-level open';
  String descendantOpen(int count) => zh ? '$count 项未完成' : '$count open';
  String get descendantAllDone => zh ? '已全部结束' : 'All finished';
  String get descendantScopeHint =>
      zh ? '含所有层级的子任务' : 'Includes subtasks at every level';
  String get parentPathSeparator => ' › ';
  String dueOn(String date) => zh ? '$date 截止' : 'Due $date';
  String moreItems(int count) => zh ? '还有 $count 项' : '$count more';

  // ── To-do batch selection (R12 #4) ───────────────────────────────────────
  String get select => zh ? '多选' : 'Select';
  String get exitSelection => zh ? '退出多选' : 'Exit selection';
  String selectedCount(int count) => zh ? '已选 $count 项' : '$count selected';
  String get selectAll => zh ? '全选' : 'Select all';
  String get deselectAll => zh ? '取消全选' : 'Clear selection';
  String selectTodo(String summary) => zh ? '选择 $summary' : 'Select $summary';
  String deselectTodo(String summary) =>
      zh ? '取消选择 $summary' : 'Deselect $summary';
  String batchLockedHint(int count) =>
      zh ? '$count 项重复待办不可选' : '$count repeating items can’t be selected';
  String get batchComplete => zh ? '完成' : 'Complete';
  String get batchDelete => zh ? '删除' : 'Delete';
  String get batchSetDue => zh ? '改截止日期' : 'Change due date';
  String get batchSetCalendar => zh ? '改日历' : 'Change calendar';
  String get batchPinTop => zh ? '置顶' : 'Pin to top';
  String get batchPinBottom => zh ? '置底' : 'Pin to bottom';
  String get batchUnpin => zh ? '取消置顶' : 'Unpin';
  String batchPinnedTop(int count) =>
      zh ? '已置顶 $count 项' : 'Pinned $count to top';
  String batchPinnedBottom(int count) =>
      zh ? '已置底 $count 项' : 'Pinned $count to bottom';
  String batchUnpinned(int count) => zh ? '已取消置顶 $count 项' : 'Unpinned $count';
  String batchDeleteTitle(int count) =>
      zh ? '把 $count 项移到回收站？' : 'Move $count items to trash?';
  String get batchDeleteBody => zh
      ? '可以从回收站恢复，也可以立即撤销。'
      : 'You can restore them from trash or undo right away.';
  String get batchDeleteConfirm => zh ? '移到回收站' : 'Move to trash';
  String batchCompleted(int count) => zh ? '已完成 $count 项' : 'Completed $count';
  String batchDeleted(int count) =>
      zh ? '已移到回收站 $count 项' : 'Moved $count to trash';
  String batchDueChanged(int count) =>
      zh ? '已改截止日期 $count 项' : 'Changed due date for $count';
  String batchCalendarChanged(int count) =>
      zh ? '已改日历 $count 项' : 'Changed calendar for $count';
  String batchSkippedRecurring(int count) =>
      zh ? '跳过 $count 项重复系列' : 'Skipped $count recurring';
  String batchSkippedInvalidDate(int count) =>
      zh ? '跳过 $count 项（开始晚于截止）' : 'Skipped $count (start after due)';
  String batchSkippedOther(int count) => zh ? '跳过 $count 项' : 'Skipped $count';
  String batchSkippedSummary(List<String> parts) =>
      zh ? '已跳过：${parts.join('、')}' : 'Skipped: ${parts.join(', ')}';
  String batchResultWithSkips(String result, String skipped) =>
      zh ? '$result；$skipped' : '$result; $skipped';
  String get batchNothingChanged => zh ? '没有可更改的记录' : 'Nothing was changed';
  String get batchFailed =>
      zh ? '批量操作失败，请重试' : 'Batch action failed. Try again.';

  // ── Today ────────────────────────────────────────────────────────────────
  String get dataLoadError => zh ? '数据暂时无法读取' : 'Data is unavailable';
  String get recurrenceLoadError => zh
      ? '部分重复待办无法展开，请打开待办检查重复设置'
      : 'Some repeating tasks could not be expanded. Open them to check their repeat settings.';
  String get todayLoadError => zh ? '今天暂时读不出来' : 'Today is unavailable';
  String localDataError(Object error) => zh
      ? '本地数据暂时无法打开，请重启应用后重试。'
      : 'Local data could not be opened right now. Restart the app and try again.';
  String get nothingRunning =>
      zh ? '今天没有进行中的日程' : 'Nothing on the clock right now';
  String get blankPartOfToday =>
      zh ? '空白也是今天的一部分。' : 'Blank space is part of today.';
  String get missedRecurring => zh ? '遗漏的重复待办' : 'Missed repeats';
  String get nothingPlanned => zh ? '今天还没有安排' : 'Nothing planned yet';
  String get todayEmptyBodyWide => zh
      ? '日程、计划执行和截止会按时间出现在这里。去未安排里挑一件安排到今天。'
      : 'Events, plans and deadlines appear here in time order. Pick one from Unscheduled and plan it for today.';
  String get noDueToday => zh
      ? '今天没有截止的待办。去未安排里挑一件。'
      : 'Nothing is due today. Pick one from Unscheduled.';

  /// Desktop Today's left column opens with this zone label (today.js `.zone`).
  String get attentionZone => zh ? '需要处理' : 'Needs attention';

  /// Phone Today's timeline section (mobile.js `今天的时间`), with its own
  /// "打开日历" action that switches to Calendar · Day.
  String get todayTimeline => zh ? '今天日程' : "Today's schedule";
  String get openCalendar => zh ? '打开日历' : 'Open calendar';

  /// mobile.js prints a one-line hint when today's timeline is empty, not the
  /// full empty state the desktop column uses.
  String get noTimelineToday => zh ? '今天没有行程。' : 'Nothing on today’s timeline.';
  String get running => zh ? '正在进行' : 'Happening now';
  String get next => zh ? '接下来' : 'Up next';
  String get planSuffix => zh ? ' · 计划' : ' · Plan';
  String completedNamed(String summary) =>
      zh ? '已完成「$summary」' : 'Completed “$summary”';
  String markedIncomplete(String summary) =>
      zh ? '已恢复「$summary」' : 'Reopened “$summary”';
  String get completionFailed =>
      zh ? '完成状态没有写入，请重试' : 'Completion could not be saved. Retry.';
  String get snoozedReminder => zh ? '已稍后提醒：1 小时后' : 'Snoozed for 1 hour';
  String movedToTrash(String summary) =>
      zh ? '已移到回收站：$summary' : 'Moved to trash: $summary';
  String skippedInstance(String summary) =>
      zh ? '已跳过本次：$summary' : 'Skipped this occurrence: $summary';
  String unplannedDoor(int count) =>
      zh ? '还有 $count 个未安排待办' : '$count unscheduled to-dos waiting';
  String get pickOneForToday => zh ? '挑一件安排到今天' : 'Pick one for today';

  /// mobile.js `.m-weak` ends with just 去安排 — the phone row is too narrow
  /// for the desktop sentence.
  String get goArrange => zh ? '去安排' : 'Schedule';
  String headMeta(String clock, int due, int overdue) {
    if (zh) {
      return '$clock · $due 项今天截止'
          '${overdue > 0 ? ' · $overdue 项逾期' : ''}';
    }
    return '$clock · $due due today'
        '${overdue > 0 ? ' · $overdue overdue' : ''}';
  }

  // ── Todo ─────────────────────────────────────────────────────────────────
  String get dueUnplanned => zh ? '有截止但未安排' : 'Has a deadline, not scheduled';
  String get noDueUnplanned => zh ? '无截止未安排' : 'No deadline, not scheduled';
  String get recurringSeries => zh ? '重复系列' : 'Recurring series';
  String get later => zh ? '之后' : 'Later';
  String get allPlannedTitle => zh ? '所有待办都有计划执行时间' : 'Every to-do has a time';
  String get allPlannedBody => zh
      ? '没有可放进时间的未安排项。可以在日历里拖动或重排已有计划。'
      : 'Nothing is waiting to be placed. Drag or rearrange existing plans in the calendar.';
  String get noMatchingTodos => zh ? '还没有匹配的待办' : 'No matching to-dos';
  String get noMatchingBody =>
      zh ? '清除筛选，查看其余待办。' : 'Clear the filters to see your other to-dos.';
  String noDueOn(String date) => zh ? '$date 没有截止' : 'Nothing due on $date';
  String get noDueOnBody => zh
      ? '截止是约束，不是每天必须有事。换一天，或创建一条带截止的待办。'
      : 'A deadline is a constraint, not a daily obligation. Try another day, or create one with a deadline.';
  String createWithDue(String date) =>
      zh ? '新建 $date 截止的待办' : 'New to-do due $date';

  // Row metadata (today.js `todoRowHTML` bits).
  String arrangedOn(String date, String start) =>
      zh ? '已安排 $date $start' : 'Planned $date $start';
  String missedTimes(int count) => zh ? '已遗漏 $count' : 'Missed $count';
  String completedOn(String date) => zh ? '完成于 $date' : 'Done $date';

  // The phone row spells the same facts differently (mobile.js `mRow`):
  // the plan trails its date ("12/7 15:00 已安排") and a miss counts
  // occurrences ("遗漏 3 次").
  String arrangedOnMobile(String date, String start) =>
      zh ? '$date $start 已安排' : 'Planned $date $start';
  String missedTimesMobile(int count) => zh ? '遗漏 $count 次' : 'Missed $count';
  String get chooseOccurrenceToComplete =>
      zh ? '选择要完成的本次' : 'Choose which occurrence to complete';
  String get seriesLastOne => zh ? '这是最后一次' : 'Last one';
  String seriesRemaining(int count) => zh ? '还剩 $count 次' : '$count left';
  String get seriesEnded => zh ? '系列已结束' : 'Series ended';

  // ── Composer ─────────────────────────────────────────────────────────────
  String get eventTitle => zh ? '日程标题' : 'Event title';
  String get todoTitle => zh ? '待办标题' : 'To-do title';
  String get chooseCalendar => zh ? '选择日历' : 'Choose calendar';
  String get noTime => zh ? '不设时间' : 'No time';
  String get adding => zh ? '添加中…' : 'Adding…';
  String get add => zh ? '添加' : 'Add';
  String added(String summary) => zh ? '已添加：$summary' : 'Added: $summary';
  String saveFailed(Object error) =>
      zh ? '保存失败，请重试。' : 'Could not save. Please try again.';
  String get composerTodoHint => zh ? '要做什么？' : 'What needs doing?';
  String get composerEventHint => zh ? '日程标题' : 'Event title';
  String get createTodoAction => zh ? '创建待办' : 'Create to-do';
  String get createEventAction => zh ? '创建日程' : 'Create event';
  String get composerTodoFootHint => zh
      ? 'Enter 创建待办 · 其余字段可稍后补'
      : 'Enter creates the to-do · the rest can wait';
  String get composerEventFootHint =>
      zh ? 'Enter 创建日程' : 'Enter creates the event';
  String get setDue => zh ? '设置截止' : 'Set deadline';
  String dueChip(String label) => zh ? '截止 $label' : 'Due $label';
  String get scheduleTime => zh ? '安排时间' : 'Schedule';
  String planChip(String label) => zh ? '安排 $label' : 'Plan $label';
  String get setRepeat => zh ? '重复' : 'Repeat';
  String get setLocation => zh ? '地点' : 'Place';
  String get setTags => zh ? '标签' : 'Tags';
  String inlineTagCreate(String name) => zh ? '新建 #$name' : 'Create #$name';
  String tagCount(int count) => zh ? '$count 个标签' : '$count tags';
  String get setReminders => zh ? '添加提醒' : 'Add reminder';
  String reminderCount(int count) => zh ? '$count 条提醒' : '$count reminders';
  String get setAttachments => zh ? '附件' : 'Attachments';
  String attachmentCount(int count) => zh ? '$count 个附件' : '$count attachments';
  String get fromSearch => zh ? '来自搜索' : 'From search';
  String get moreFields => zh ? '展开更多字段' : 'More fields';
  String get fewerFields => zh ? '收起更多字段' : 'Fewer fields';
  String get minimizeComposer => zh ? '收起创建器' : 'Minimize';
  String get discardDraftAction => zh ? '放弃草稿' : 'Discard draft';
  String get draftExistsTitle => zh ? '现有草稿还在' : 'There is a live draft';
  String get draftExistsBody => zh
      ? '当前有一份未提交的草稿。继续新建会把它覆盖；继续编辑草稿则不会丢失任何内容。'
      : 'An unsubmitted draft is open. Creating a new object would replace it; continuing the draft loses nothing.';
  String get keepDraft => zh ? '保留草稿，继续编辑' : 'Keep the draft';
  String get discardAndNew => zh ? '放弃旧草稿并新建' : 'Discard it and create';
  String get continueDraft => zh ? '继续未完成的草稿' : 'Continue draft';
  String get draftExists => zh ? '有未完成草稿' : 'Draft in progress';
  String get composerNotesHint => zh ? '补充说明…' : 'Add notes…';
  String get defaultBadge => zh ? '默认' : 'Default';
  String nlpSetDue(String label) => zh ? '设为截止 $label' : 'Set deadline $label';
  String nlpReplaceDue(String label) =>
      zh ? '替换截止为 $label' : 'Replace deadline with $label';
  String nlpSetPlan(String label) => zh ? '安排时间 $label' : 'Schedule $label';
  String nlpReplacePlan(String label) =>
      zh ? '替换安排为 $label' : 'Replace plan with $label';
  String nlpSetEventTime(String label) =>
      zh ? '设为日程时间 $label' : 'Set event time $label';
  String nlpReplaceEventTime(String label) =>
      zh ? '替换日程时间为 $label' : 'Replace event time with $label';
  String nlpSetRepeat(String label) => zh ? '设为重复 $label' : 'Repeat $label';
  String nlpReplaceRepeat(String label) =>
      zh ? '替换重复为 $label' : 'Replace repeat with $label';
  String get nlpIgnore => zh ? '忽略' : 'Ignore';
  String get nlpBadDate =>
      zh ? '这句话里的日期不存在，已忽略。' : 'That date does not exist. Ignored.';
  String get nlpBadTime =>
      zh ? '这句话里的时刻无效，已忽略。' : 'That clock reading is invalid. Ignored.';
  String get nlpBadRepeat =>
      zh ? '这句话里的重复规则无效，已忽略。' : 'That repeat rule is invalid. Ignored.';
  String get discardConfirmTitle => zh ? '放弃草稿？' : 'Discard draft?';
  String get discardConfirmBody => zh
      ? '当前未提交的内容会被丢弃，关闭创建器后也不会保留。'
      : 'The unsubmitted content will be lost, and it will not be kept when the composer closes.';
  String get draftDiscarded => zh ? '草稿已放弃' : 'Draft discarded';
  String get composerTitleRequired => zh ? '先写一个标题' : 'Add a title first';
  String get captureTitle => zh ? '快速记录' : 'Quick capture';
  String get captureLandingLabel => zh ? '落点' : 'Landing';
  String captureLandingToday(String date) =>
      zh ? '今天 · $date' : 'Today · $date';
  String captureLandingSelected(String date) =>
      zh ? '选定日 · $date' : 'Selected · $date';
  String get captureContinueDraft =>
      zh ? '有未完成草稿 · 继续编辑' : 'Draft in progress · Continue editing';
  String captureNlpDetected(String label) =>
      zh ? '识别到「$label」' : 'Detected “$label”';
  String get captureSetDue => zh ? '设为截止' : 'Set deadline';
  String get captureSetRepeat => zh ? '设为重复' : 'Set repeat';
  String get moreOptions => zh ? '更多选项 ›' : 'More options ›';
  String get collapseMore => zh ? '收起更多' : 'Collapse more';
  String get saveFailedRetry => zh ? '保存失败，请重试' : 'Save failed. Retry.';
  String get viewAction => zh ? '查看' : 'View';
  String get eventEndAfterStart =>
      zh ? '日程结束需要晚于开始' : 'An event must end after it starts';
  String get reminderInPast => zh
      ? '提醒时间已过，请选择未来时间或移除提醒'
      : 'Reminder time has passed; choose a future time or remove it';
  String get planOutsideRule => zh
      ? '这段计划不在当前重复规则的任何重复日期上；请调整计划日期或重复规则后再创建。'
      : 'That plan does not fall on any occurrence of the repeat rule. Adjust the date or the rule, then create.';
  String get planRuleMismatchTitle =>
      zh ? '计划与重复规则不符' : 'Plan does not match the repeat rule';
  String get adjustPlan => zh ? '返回修改' : 'Adjust';
  String get saveWithoutPlan => zh ? '仅保存待办' : 'Save to-do only';
  String get duePickerTitle => zh ? '截止' : 'Deadline';
  String get duePickerNote => zh
      ? '截止是约束，不是计划。计划执行时间在日历和 Today 时间轴上。'
      : 'A deadline is a constraint, not a plan. Plans live on the calendar and the Today timeline.';
  String get dateOnlyLabel => zh ? '仅日期' : 'Date only';
  String get dateAndTimeLabel => zh ? '日期+时间' : 'Date + time';
  String get thisWeekend => zh ? '本周末' : 'This weekend';
  String get nextMonday => zh ? '下周一' : 'Next Monday';
  String get clearDue => zh ? '清除截止' : 'Clear deadline';
  String get schedulePickerTitle => zh ? '计划执行时间' : 'Plan time';
  String get schedulePickerNote => zh
      ? '计划执行会出现在日历和 Today 时间轴上；截止时间不受影响。'
      : 'A plan appears on the calendar and Today timeline. The deadline is unaffected.';
  String get pickStartFirst => zh ? '先选一个开始时刻' : 'Pick a start time first';
  String get endBeforeStart =>
      zh ? '结束需要晚于开始' : 'The end must be after the start';
  String get crossesMidnight => zh ? '跨日' : 'Next day';
  String get busyToday => zh ? '当天已有安排' : 'Already planned that day';
  String durationMinutes(int minutes) => zh ? '$minutes 分钟' : '$minutes min';
  String get eventTimeTitle => zh ? '日程时间' : 'Event time';
  String get timedRange => zh ? '指定时段' : 'Timed';
  String get browsePickerNote =>
      zh ? '点日期立即生效 · 只改浏览，不写数据' : 'Tap a date to browse · nothing is written';
  String get previousMonth => zh ? '上个月' : 'Previous month';
  String get nextMonth => zh ? '下个月' : 'Next month';
  String get previousYear => zh ? '上一年' : 'Previous year';
  String get nextYear => zh ? '下一年' : 'Next year';
  String get filterTodos => zh ? '筛选待办' : 'Filter to-dos';
  String get filterNote => zh
      ? '筛选只作用于当前浏览；不会改任何待办的日历或标签。'
      : 'Filters only affect this view. No to-do calendar or tag is changed.';
  String get clearFilters => zh ? '清除筛选' : 'Clear filters';

  // ── AI autonomy judgement (R9.1 §53) ─────────────────────────────────────
  String get autonomySection => zh ? 'AI 判定' : 'AI judgement';
  String get autonomyAutonomous => zh ? 'AI 可自主' : 'AI can do it';
  String get autonomyHumanRequired => zh ? '需人类参与' : 'Needs human';
  String get autonomyUnset => zh ? '未判定' : 'Not judged';
  String get autonomyReason => zh ? '判定理由' : 'Reason';
  String autonomyLabel(String? value) => r9AutonomyLabel(zh, value);
  String get arrange => zh ? '安排' : 'Schedule';
  String arranged(String date, String start, String end) =>
      zh ? '已安排 $date $start–$end' : 'Scheduled $date $start–$end';
  String get arrangeFailed =>
      zh ? '安排失败，请重试。' : 'Could not schedule it. Try again.';

  // ── Agent execution lease ────────────────────────────────────────────────
  String get claimInProgress => zh ? '执行中' : 'In progress';
  String get claimExpired => zh ? '租约已过期' : 'Lease expired';
  String claimMinutesLeft(int minutes) =>
      zh ? '剩 $minutes 分' : '$minutes min left';
  String claimRemaining(String duration) =>
      zh ? '剩余租约 $duration' : 'Lease left $duration';
  String get activeClaim => zh ? '执行租约' : 'Active claim';
  String get forceReleaseClaim => zh ? '强制释放' : 'Force release';
  String get claimForceReleased => zh ? '已强制释放认领' : 'Claim released';
  String get claimForceReleaseFailed =>
      zh ? '强制释放失败，请重试' : 'Could not release the claim; try again';

  // ── Search ───────────────────────────────────────────────────────────────
  String todosCount(int count) => zh ? '待办 · $count' : 'To-dos · $count';
  String eventsCount(int count) => zh ? '日程 · $count' : 'Events · $count';
  String noResults(String query) =>
      zh ? '没有找到「$query」' : 'Nothing found for “$query”';

  String get searchPlaceholder =>
      zh ? '搜索待办、日程、标签、日历…' : 'Search to-dos, events, tags, calendars…';
  String get searchPlaceholderMobile =>
      zh ? '搜索待办、日程、标签' : 'Search to-dos, events, tags';
  String get searchEmptyTitle => zh ? '搜索待办与日程' : 'Search to-dos and events';
  String get searchEmptyBody => zh
      ? '标题、备注、地点、日历名与标签都会命中；输入即搜，不用按回车。'
      : 'Titles, notes, places, calendar names and tags all match. Type to search — no Enter needed.';
  String get searchCanSearch => zh ? '可以搜' : 'What matches';
  String get searchHintTodo => zh ? '待办标题 · 备注' : 'To-do title · notes';
  String get searchHintEvent =>
      zh ? '日程标题 · 备注 · 地点' : 'Event title · notes · place';
  String get searchHintTag => zh ? '日历名 · 标签名' : 'Calendar name · tag name';
  String get searchNoFakeRecent => zh
      ? '输入关键词开始搜索标题、备注、地点或标签。'
      : 'Type a keyword to search titles, notes, places or tags.';
  String get searchCreateTodo => zh ? '新建待办' : 'New to-do';
  String get searchCreateEvent => zh ? '新建日程' : 'New event';
  String searchCreateHint(String query) => zh
      ? '可以直接创建一个同名对象；类型由你选，不会因为标题像日程就自动建成日程。'
      : 'You can create an object with this name directly. You pick the type — a title that sounds like an event is not silently made one.';
  String searchMore(int count) =>
      zh ? '还有 $count 条，继续加载' : '$count more — keep loading';
  String get searchMorePlain => zh ? '继续加载' : 'Load more';
  String get searchOpenTip => zh ? '打开详情' : 'Open details';
  String get searchEscTip => zh ? 'Esc 关闭' : 'Esc closes';
  String get searchGlobalTip => zh ? '⌘K 全局搜索' : '⌘K global search';
  String get searchLiveFilter =>
      zh ? '本地数据 · 实时过滤' : 'Local data · live filter';
  String get searchTypeToSearch => zh ? '输入即可搜索' : 'Type to search';
  String get searchDueSuffix => zh ? '截止' : 'due';
  String get badgeTodo => zh ? '待办' : 'To-do';
  String get badgeRecurringTodo => zh ? '重复待办' : 'Repeating';
  String get badgeEvent => zh ? '日程' : 'Event';
  String get badgeRecurringEvent => zh ? '重复日程' : 'Repeating event';
  String get badgeDone => zh ? '已完成' : 'Done';
  String get searchLoading => zh ? '正在搜索…' : 'Searching…';
  String get searchFailed =>
      zh ? '搜索没有完成，请重试' : 'The search could not finish. Please retry.';
  String get searchFailedBody => zh
      ? '搜索失败，数据没有丢失，请重试。'
      : 'Search failed. Your data is safe — please try again.';

  // ── Search filters (R12 B3.4) ────────────────────────────────────────────
  String get searchFilter => zh ? '筛选' : 'Filter';
  String get searchFilterTitle => zh ? '筛选搜索' : 'Filter search';
  String get searchFilterAll => zh ? '全部' : 'All';
  String get searchFilterStatus => zh ? '完成状态' : 'Status';
  String get searchFilterOpen => zh ? '未完成' : 'Open';
  String get searchFilterCompleted => zh ? '已完成' : 'Completed';
  String get searchFilterDate => zh ? '日期范围' : 'Date range';
  String get searchFilterToday => zh ? '今天' : 'Today';
  String get searchFilterNext7 => zh ? '未来 7 天' : 'Next 7 days';
  String get searchFilterThisMonth => zh ? '本月' : 'This month';
  String get searchFilterCustom => zh ? '自定义' : 'Custom';
  String get searchFilterFrom => zh ? '从' : 'From';
  String get searchFilterTo => zh ? '到' : 'To';
  String get searchFilterCalendar => zh ? '日历' : 'Calendar';
  String get searchFilterTag => zh ? '标签' : 'Tag';
  String get searchFilterNote => zh
      ? '筛选只缩小搜索结果，不改变相关度排序；日程没有完成状态，因此选择完成或未完成时不显示日程。'
      : 'Filters narrow results without changing relevance order. Events have no completion state, so choosing Open or Completed hides events.';
  String get searchFilterClear => zh ? '清除筛选' : 'Clear filters';
  String searchFilterActive(int count) =>
      zh ? '已筛选 $count 项' : '$count filters active';
  String get searchFilterEmpty =>
      zh ? '没有符合筛选条件的结果' : 'No results match these filters';
  String get searchFilterEmptyBody =>
      zh ? '放宽或清除筛选条件后再试。' : 'Loosen or clear the filters and try again.';
  String get searchFilterDateNone => zh ? '不限' : 'Any';
  String get searchFilterPickDate => zh ? '选择日期' : 'Pick date';

  // ── AI ───────────────────────────────────────────────────────────────────
  String get aiIntro => zh
      ? '连接一个 OpenAI 兼容的 Chat Completions 接口。密钥加密保存在本机系统安全存储中，发起请求时作为鉴权头发送到你配置的接口地址。'
      : 'Connect an OpenAI-compatible Chat Completions API. The key is kept in this device’s secure storage and is sent as an Authorization header to the endpoint you configure when a request is made.';
  String currentConfig(String baseUrl, String model) =>
      zh ? '当前：$baseUrl · $model' : 'Current: $baseUrl · $model';
  String get model => zh ? '模型' : 'Model';
  String get saving => zh ? '保存中…' : 'Saving…';
  String get saveConfig => zh ? '保存配置' : 'Save settings';
  String get send => zh ? '发送' : 'Send';
  String get noCalendarYet =>
      zh ? '还没有日历，先创建一个。' : 'No calendar yet. Create one first.';
  String addAll(int count) => zh ? '添加 $count 项' : 'Add $count items';
  String get account => zh ? '账号' : 'Account';
  String get server => zh ? '服务器' : 'Server';
  String get status => zh ? '状态' : 'Status';
  String get email => zh ? '邮箱' : 'Email';
  String get password => zh ? '密码' : 'Password';
  String get invalidUrl => zh
      ? '服务器地址需要是完整的 http(s) 地址。'
      : 'Enter a complete http(s) server address.';
  String get invalidEmail =>
      zh ? '邮箱格式不对。' : 'That email address looks invalid.';
  String get passwordRequired => zh ? '请输入密码。' : 'Enter your password.';
  String get passwordTooShort =>
      zh ? '注册密码至少 8 位。' : 'A new password needs at least 8 characters.';
  String get emailExists =>
      zh ? '这个邮箱已经注册过了。' : 'That email is already registered.';
  String get invalidCredentials => zh ? '邮箱或密码不对。' : 'Wrong email or password.';
  String get spaces => zh ? '空间' : 'Spaces';
  String get spaceFilterPersonal => zh ? '个人' : 'Personal';
  String get spaceFilterShared => zh ? '共享' : 'Shared';
  String get keepOneCalendarVisible =>
      zh ? '至少需要保留一个可见日历' : 'At least one calendar must stay visible.';
  String get allocationNoLongerActive =>
      zh ? '该计划已不再处于有效状态。' : 'This planned block is no longer active.';
  String get allocationUnresolvedOccurrence => zh
      ? '该计划关联的重复实例无效，无法移动。'
      : 'This planned block refers to an unresolved occurrence.';
  String get recurringScheduleNeedsOccurrence => zh
      ? '重复待办必须先选择具体实例后再安排。'
      : 'Select a specific occurrence before scheduling a recurring to-do.';
  String get occurrenceNotInSeries => zh
      ? '所选实例不属于当前重复系列。'
      : 'That occurrence does not belong to the current series.';
  String get someCalendarsHiddenTitle =>
      zh ? '当前有已隐藏的日历' : 'Some calendars are hidden';
  String get calendarHiddenAgendaBody => zh
      ? '这天的部分安排可能位于已隐藏的日历中，可在顶部筛选中重新显示。'
      : 'Some items for this day may be in hidden calendars. Re-enable them in the calendar filter.';
  String get todayHiddenTimelineNote =>
      zh ? '部分日程或计划位于已隐藏的日历中' : 'Some items are in hidden calendars';
  String get todayHiddenDueEmpty => zh
      ? '今天没有可见的截止待办（部分日历已隐藏）'
      : 'No visible due to-dos today (some calendars are hidden)';
  String get todayHiddenTimelineBody => zh
      ? '今天的安排位于已隐藏的日历中，可在日历筛选中重新显示。'
      : 'Today’s scheduled items belong to hidden calendars. Re-enable them in Calendar filters.';
}

/// Process-wide accessor: the table is stateless and reads [R9Locale] live.
const R9Strings r9s = R9Strings();
