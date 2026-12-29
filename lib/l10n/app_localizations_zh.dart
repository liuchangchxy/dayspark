// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get preview => '预览';

  @override
  String get unsupportedLegacyRecurrence => '导入的重复规则语法无效或暂不支持，不能安排这次重复。';

  @override
  String get dateOnly => '仅日期';

  @override
  String get recurrenceRule => '重复规则';

  @override
  String get appName => 'DaySpark';

  @override
  String get loadMore => '加载更多';

  @override
  String get myCalendars => '我的日历';

  @override
  String get allTags => '全部标签';

  @override
  String get newCalendar => '新建日历';

  @override
  String get editCalendar => '编辑日历';

  @override
  String get deleteCalendar => '删除日历';

  @override
  String get calendarName => '日历名称';

  @override
  String get cannotDeleteOnlyCalendar => '无法删除唯一的日历';

  @override
  String get calendar => '日历';

  @override
  String get calendarsShown => '显示哪些日历';

  @override
  String get todos => '待办';

  @override
  String get settings => '设置';

  @override
  String get search => '搜索';

  @override
  String get newEvent => '新建日程';

  @override
  String get newTodo => '新建待办';

  @override
  String get save => '保存';

  @override
  String get cancel => '取消';

  @override
  String get delete => '删除';

  @override
  String get remove => '移除';

  @override
  String get create => '创建';

  @override
  String get title => '标题';

  @override
  String get description => '备注';

  @override
  String get location => '地点';

  @override
  String get startDate => '重复开始';

  @override
  String get endDate => '结束日期';

  @override
  String get dueDate => '截止日期';

  @override
  String get dueTime => '具体时间';

  @override
  String get allDay => '全天';

  @override
  String overdueDays(int count) {
    return '逾期 $count 天';
  }

  @override
  String get priority => '优先级';

  @override
  String get priorityNone => '无';

  @override
  String get priorityLow => '低';

  @override
  String get priorityMedium => '中';

  @override
  String get priorityHigh => '高';

  @override
  String get tags => '标签';

  @override
  String tagRemoved(String name) {
    return '已移除标签「$name」';
  }

  @override
  String get deleteTag => '删除标签';

  @override
  String get tagName => '标签名称';

  @override
  String get noTags => '暂无标签';

  @override
  String get dayView => '日视图';

  @override
  String get plannedExecution => '计划执行';

  @override
  String get addTag => '添加标签';

  @override
  String get aiConfig => 'AI 配置';

  @override
  String get aiAssistant => 'AI 助手';

  @override
  String get apiKey => 'API 密钥';

  @override
  String get baseUrl => '接口地址';

  @override
  String get model => '模型';

  @override
  String get notifications => '通知';

  @override
  String get appearance => '外观';

  @override
  String get theme => '主题';

  @override
  String get themeSystem => '跟随系统';

  @override
  String get themeLight => '浅色模式';

  @override
  String get themeDark => '深色模式';

  @override
  String get about => '关于';

  @override
  String get noResults => '没有找到结果';

  @override
  String get noCalendar => '没有可用的日历，请先在设置中添加。';

  @override
  String get today => '今天';

  @override
  String get day => '日';

  @override
  String get week => '周';

  @override
  String get month => '月';

  @override
  String get overdue => '逾期';

  @override
  String get tomorrow => '明天';

  @override
  String get notSet => '未设置';

  @override
  String get events => '日程';

  @override
  String get upcoming => '接下来';

  @override
  String get quickAdd => '快速添加';

  @override
  String durationMinutes(int minutes) {
    return '$minutes 分';
  }

  @override
  String get shown => '显示';

  @override
  String get hidden => '隐藏';

  @override
  String get widgetNoPlans => '今天没有安排';

  @override
  String get widgetAll => '全部';

  @override
  String get widgetNoTodos => '没有待办';

  @override
  String get widgetAllTodosDone => '今天的待办都完成了';

  @override
  String get widgetAllPlansDone => '今天的安排都完成了';

  @override
  String get widgetLater => '接下来';

  @override
  String get widgetDueToday => '今天要做';

  @override
  String get widgetSelectedDayEmpty => '这一天没有安排';

  @override
  String get widgetCompletedCountTemplate => '已完成 %n';

  @override
  String get widgetMoreCountTemplate => '还有 %n 项';

  @override
  String get widgetOverdueCountTemplate => '%n 项逾期';

  @override
  String get widgetBackToMonth => '月';

  @override
  String get widgetOpenToUpdate => '打开 DaySpark 以更新';

  @override
  String get widgetStale => '数据待更新';

  @override
  String get widgetAddTodo => '+ 待办';

  @override
  String get widgetAddEvent => '+ 日程';

  @override
  String get widgetQuickAddHint => '添加待办';

  @override
  String get widgetSaveFailed => '保存失败，请重试';

  @override
  String get export => '导出';

  @override
  String get restore => '恢复';

  @override
  String get restoreBackup => '从 DaySpark 备份恢复';

  @override
  String get restoreInvalidFile => '这个文件不是有效的 DaySpark 备份';

  @override
  String backupExportedAt(String date) {
    return '导出于 $date';
  }

  @override
  String get duplicates => '重复';

  @override
  String get failedRows => '失败';

  @override
  String get importedRows => '已导入';

  @override
  String get restoreFailed => '恢复失败';

  @override
  String get import => '导入';

  @override
  String get attachments => '附件';

  @override
  String get add => '添加';

  @override
  String exportedTo(String path) {
    return '已导出到 $path';
  }

  @override
  String get exportFailed => '导出失败';

  @override
  String get noCalendarToImport => '没有可用的日历来导入数据';

  @override
  String get importFailed => '导入失败';

  @override
  String get error => '出错了，请重试。';

  @override
  String get endBeforeStart => '结束时间必须晚于开始时间';

  @override
  String get retry => '重试';

  @override
  String get scheduleTime => '安排时间';

  @override
  String get apply => '应用';

  @override
  String get noAttachments => '暂无附件';

  @override
  String get completed => '已完成';

  @override
  String get dayAfterTomorrow => '后天';

  @override
  String get nextWeek => '下周';

  @override
  String get thisWeekend => '本周末';

  @override
  String get timeLabel => '时间';

  @override
  String get custom => '自定义';

  @override
  String get skip => '跳过';

  @override
  String get ok => '确定';

  @override
  String get inbox => '未安排';

  @override
  String get trash => '回收站';

  @override
  String get emptyTrash => '清空回收站';

  @override
  String get permanentDelete => '永久删除';

  @override
  String get moveToTrash => '移到回收站';

  @override
  String get confirmPermanentDelete => '永久删除？此操作无法撤销。';

  @override
  String get confirmEmptyTrash => '确定永久删除回收站中的所有项目？';

  @override
  String get yesterday => '昨天';

  @override
  String get checkUpdate => '检查更新';

  @override
  String get upToDate => '已是最新版本';

  @override
  String get currentVersion => '当前版本';

  @override
  String get customProvider => '自定义';

  @override
  String get detectModels => '探测模型';

  @override
  String get noModelsFound => '未找到模型';

  @override
  String get data => '数据';

  @override
  String get undo => '撤销';

  @override
  String get deleted => '已删除';

  @override
  String deletedOn(String date) {
    return '删除于 $date';
  }

  @override
  String get markComplete => '标记完成';

  @override
  String get snooze => '稍后提醒';

  @override
  String get snoozeOneHour => '稍后提醒 1 小时';

  @override
  String get reminderChannelDescription => '日程与待办的提醒通知';

  @override
  String get feedback => '反馈';

  @override
  String get feedbackHint => '描述你的反馈或 Bug…';

  @override
  String get feedbackCopied => '反馈已复制到剪贴板';

  @override
  String get schedule => '安排';

  @override
  String get eventReminder => '日程提醒';

  @override
  String get todoReminder => '待办提醒';

  @override
  String get snoozedReminder => '已稍后提醒';

  @override
  String get eventStartingSoon => '日程即将开始';

  @override
  String get alarmStopButton => '停止';

  @override
  String get taskDueSoon => '待办即将截止';

  @override
  String get openAttachment => '打开附件';

  @override
  String get attachmentLocalOnly => '未上传';

  @override
  String get attachmentUnavailable => '该附件尚未同步到本设备';

  @override
  String get editTag => '编辑标签';

  @override
  String get notificationPermission => '通知权限';

  @override
  String get systemAlarm => '系统闹钟';

  @override
  String get systemAlarmDesc => '提醒时播放闹钟铃声';

  @override
  String get exactAlarmTitle => '精确定时权限';

  @override
  String get exactAlarmDesc => '授予后提醒才能准点响';

  @override
  String get aiParse => 'AI 解析';

  @override
  String get language => '语言';

  @override
  String get languageSystem => '跟随系统';

  @override
  String get languageZh => '中文';

  @override
  String get languageEn => 'English';

  @override
  String get reminders => '提醒';

  @override
  String reminderBeforeMinutes(int count) {
    return '提前 $count 分钟';
  }

  @override
  String reminderBeforeHours(int count) {
    return '提前 $count 小时';
  }

  @override
  String reminderBeforeDays(int count) {
    return '提前 $count 天';
  }

  @override
  String get addReminder => '添加提醒';

  @override
  String get noReminders => '未设置提醒';

  @override
  String get reminderTriggerTime => '提醒时间';

  @override
  String get reminder => '提醒';

  @override
  String get subtasks => '子任务';

  @override
  String get addSubtask => '添加子任务';

  @override
  String get noSubtasks => '无子任务';

  @override
  String get subtaskHint => '子任务文本';

  @override
  String rateLimited(String repo) {
    return '请求频繁。请访问 github.com/$repo/releases 手动检查。';
  }

  @override
  String updateCheckFailed(String repo) {
    return '检查更新失败。请访问 github.com/$repo/releases。';
  }

  @override
  String get markIncomplete => '标记为未完成';

  @override
  String get account => '同步';

  @override
  String get serverUrl => '同步服务器';

  @override
  String get email => '邮箱';

  @override
  String get password => '密码';

  @override
  String get passwordRequired => '请输入密码';

  @override
  String get passwordTooShort => '密码至少 8 位';

  @override
  String get login => '登录';

  @override
  String get register => '在此服务器创建用户';

  @override
  String get logout => '退出登录';

  @override
  String get invalidCredentials => '邮箱或密码错误';

  @override
  String get authFailed => '登录失败，请检查服务器地址后重试';

  @override
  String get syncNow => '立即同步';

  @override
  String get syncing => '同步中…';

  @override
  String get syncPhaseError => '同步错误';

  @override
  String get signInAgain => '重新登录';

  @override
  String get reauthBody => '本地改动已保存在此设备，重新登录后继续同步。';

  @override
  String get synced => '已同步';

  @override
  String get syncStatusLabel => '同步状态';

  @override
  String get syncOfflinePending => '离线，本地改动待同步';

  @override
  String get syncActionRequired => '需要处理：请重新登录';

  @override
  String get syncActionRejected => '需要处理';

  @override
  String get lastSyncLabel => '上次同步';

  @override
  String get neverSynced => '从未';

  @override
  String syncRejected(String codes) {
    return '已拒绝：$codes';
  }

  @override
  String get sixThings => '六件事';

  @override
  String get sixThingsDesc => '今日清单最多显示六项，超出折叠展开';

  @override
  String moreItems(int count) {
    return '更多 ($count)';
  }

  @override
  String get hideCompleted => '隐藏已完成';

  @override
  String get searchEmptyTitle => '搜索你的日历';

  @override
  String get trashEmptyHint => '删掉的日程和待办会先留在这里，直到你彻底清空。';

  @override
  String get tagEmptyHint => '用标签给待办分类，之后可以按标签筛选。';

  @override
  String get devicesEmpty => '还没有设备上报过。';

  @override
  String deviceLastSeen(String time) {
    return '最后活跃 $time';
  }

  @override
  String get devicesLoadFailed => '设备列表加载失败';

  @override
  String get taskAllocations => '时间安排';

  @override
  String get action => '今天';

  @override
  String unplannedCount(int count) {
    return '未安排 $count 项';
  }

  @override
  String get todayTimeline => '今日安排';

  @override
  String get missed => '遗漏的重复待办';

  @override
  String missedTimes(int count) {
    return '遗漏 $count 次';
  }

  @override
  String get actionNow => '现在';

  @override
  String get edit => '编辑';

  @override
  String get done => '完成';

  @override
  String get close => '关闭';

  @override
  String get deadline => '截止';

  @override
  String get execution => '执行';

  @override
  String get repeat => '重复';

  @override
  String get repeatNever => '不重复';

  @override
  String get repeatDaily => '每天';

  @override
  String get repeatWeekly => '每周';

  @override
  String get repeatMonthly => '每月';

  @override
  String get repeatYearly => '每年';

  @override
  String get startTime => '开始';

  @override
  String get endTime => '结束';

  @override
  String get discardChanges => '放弃修改？';

  @override
  String get keepEditing => '继续编辑';

  @override
  String get discard => '放弃修改';

  @override
  String get removeAttachment => '移除附件';

  @override
  String get removeSubtask => '移除子任务';

  @override
  String get duration => '时长';

  @override
  String get searchFailed => '搜索失败，请重试。';

  @override
  String get deadlineRow => '截止';

  @override
  String calendarHasContents(int events, int todos) {
    return '这个日历里有 $events 条日程和 $todos 条待办。';
  }

  @override
  String get moveContentsTo => '移动到';

  @override
  String get deleteCalendarAndContents => '连同日历一起删除';

  @override
  String get nothingToExport => '还没有可导出的内容';

  @override
  String get accountLoadFailed => '账户信息加载失败。';

  @override
  String get copyFeedback => '复制反馈内容';

  @override
  String get couldNotOpenLink => '无法打开这个链接。';

  @override
  String get deleteThisOccurrence => '仅此次';

  @override
  String get deleteWholeSeries => '整个系列';

  @override
  String repeatUntil(String date) {
    return '直到 $date';
  }

  @override
  String get tagNameRequired => '标签名称不能为空。';

  @override
  String tagNameTooLong(int count) {
    return '标签名称最多 $count 个字符。';
  }

  @override
  String tagDeleteBody(String name) {
    return '删除标签「$name」？它也会从所有使用它的待办中移除。';
  }

  @override
  String get calendarNameRequired => '日历名称不能为空。';

  @override
  String get importIcs => '导入 .ics';

  @override
  String get exportIcs => '导出 .ics';

  @override
  String get notes => '备注';

  @override
  String get notesHint => '补充说明';

  @override
  String get byDate => '按日期';

  @override
  String get showCompleted => '显示已完成';

  @override
  String get clearFilters => '清除';

  @override
  String get allLabel => '全部';

  @override
  String get other => '其他';

  @override
  String get setDefaultCalendar => '设为默认日历';

  @override
  String get notificationsPlatformDefault => '此平台使用系统默认通知设置，没有额外的应用内选项。';

  @override
  String get general => '通用';

  @override
  String get accountAndSync => '同步';

  @override
  String get allDayLabel => '全天';

  @override
  String get moreActions => '更多';

  @override
  String get nextDay => '后一天';

  @override
  String get trayShowWindow => '显示主窗口';

  @override
  String get trayQuickCapture => '速记';

  @override
  String get trayAddDesktopWidget => '添加桌面小组件';

  @override
  String get trayQuit => '退出';
}
