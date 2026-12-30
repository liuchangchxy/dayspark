import 'r9_strings.dart';

/// Localized copy for the R9 AI proposal surface (search-ai.js / me.js).
///
/// Kept under `l10n/` so the AI page and proposal engine carry no bare copy and
/// both languages stay reviewable together.
extension R9AiStrings on R9Strings {
  String get aiLocalTitle => zh ? 'AI 助手' : 'AI assistant';
  String get aiModeProposal => zh ? '提案' : 'Proposals';
  String get aiModeChat => zh ? '对话' : 'Chat';
  String get aiChatEmpty => zh ? '还没有对话' : 'No conversation yet';
  String get aiChatEmptyBody => zh
      ? '问日程、拆解待办，或直接描述今天的安排。'
      : 'Ask about your schedule, break a to-do down, or describe your day.';
  String get aiChatPlaceholder => zh ? '问点什么…' : 'Ask anything…';
  String get aiChatSend => zh ? '发送' : 'Send';
  String get aiChatClear => zh ? '清空对话' : 'Clear chat';
  String get aiChatClearConfirm => zh
      ? '清空后本轮对话不可恢复。'
      : 'This conversation cannot be recovered after clearing.';
  String get aiChatNeedEnableTitle => zh ? '在线对话已关闭' : 'Online chat is off';
  String get aiChatNeedEnable => zh
      ? '在线对话开关已关闭；开启后即可使用已保存的模型。本地规则提案始终可用。'
      : 'Online chat is switched off; turn it on to use your saved model. Local rule proposals always work.';
  String get aiChatNeedConfigTitle =>
      zh ? '在线对话尚未配置' : 'Online chat not configured';
  String get aiChatNeedConfig => zh
      ? '还没有模型配置。填写 Base URL、API Key 与模型后即可对话。'
      : 'No model configured yet. Add a base URL, API key and model to start chatting.';
  String get aiChatNeedConfigSwitchOff => zh
      ? '还没有模型配置，在线对话开关也未开启。填写 Base URL、API Key 与模型并开启开关后即可对话；本地规则提案始终可用。'
      : 'No model is configured and online chat is off. Add a base URL, API key and model and turn on the switch to chat; local rule proposals always work.';
  String get aiGoConfigure => zh ? '去配置' : 'Set up';
  String get aiGoEnable => zh ? '去开启' : 'Turn on';
  String get aiChatOpenSettings => zh ? '打开 AI 设置' : 'Open AI settings';
  String get aiChatFailed =>
      zh ? '这条消息没有发送成功。' : 'This message did not go through.';
  String get aiChatRetry => zh ? '重试' : 'Retry';
  String get aiChatThinking => zh ? '正在回复…' : 'Replying…';
  String get aiHistoryNote => zh
      ? '提案记录只保存在本机，最多保留最近 8 条。'
      : 'Proposal history is stored on this device, keeping the latest 8 entries.';
  String get aiLocalIntro => zh
      ? '把自然语言变成可审阅的提案：本地规则解析始终可用，不联网也能生成。'
      : 'Turn a sentence into reviewable proposals. Local rule parsing always works, even offline.';
  String get aiOneLine => zh ? '一句话' : 'One sentence';
  String get aiOneLineHint => zh
      ? '明天下午三点写论文，提醒我提前 15 分钟'
      : 'Write the paper tomorrow at 3pm, remind me 15 minutes before';
  String get aiGenerate => zh ? '生成提案' : 'Generate proposal';
  String get aiConfig => zh ? '配置' : 'Configure';
  String get aiConfigTitle => zh ? '模型配置' : 'Model settings';
  String get aiStatusLocal => zh ? '本地规则可用' : 'Local rules available';
  String get aiStatusOnlineEnabled => zh ? '在线已启用' : 'Online enabled';
  String get aiStatusOnlineNeedConfig => zh ? '在线未配置' : 'Online not configured';
  String get aiStatusOnlineOff => zh ? '在线已关闭' : 'Online off';
  String get aiStatusOnlineLoading => zh ? '正在检查在线状态…' : 'Checking online status…';
  String get aiStatusOnlineError => zh ? '在线状态读取失败' : 'Online status unavailable';

  /// One status line naming both layers: local rules always work; the online
  /// layer distinguishes unconfigured (even when the switch is off), saved
  /// while disabled, and enabled with a saved config (without claiming live
  /// network connectivity).
  String aiStatusLine({required bool enabled, required bool configured}) {
    final online = !configured
        ? aiStatusOnlineNeedConfig
        : (enabled ? aiStatusOnlineEnabled : aiStatusOnlineOff);
    return '$aiStatusLocal · $online';
  }

  String get aiStatusLoadingLine => '$aiStatusLocal · $aiStatusOnlineLoading';
  String get aiStatusErrorLine => '$aiStatusLocal · $aiStatusOnlineError';

  String get aiLoadingTitle => zh ? '正在读取 AI 状态…' : 'Loading AI status…';
  String get aiLoadingBody => zh
      ? '正在检查在线开关与模型配置；本地规则提案始终可用。'
      : 'Checking the online switch and model configuration; local rule proposals stay available.';
  String get aiLoadErrorTitle =>
      zh ? '无法读取在线 AI 状态' : 'Could not load online AI status';
  String get aiLoadErrorBody => zh
      ? '请重试读取配置；本地规则提案仍可离线使用。'
      : 'Retry loading your settings. Local rule proposals remain available offline.';

  String get aiBoundaryLocalBadge =>
      zh ? '本机离线 · 确认后写入' : 'On-device · Review before write';
  String get aiBoundaryLocalNote => zh
      ? '不联网也能解析；结果先进入确认卡片，确认后才写入本机记录。'
      : 'Runs offline on this device. Every result opens a review card before anything is written.';
  String get aiBoundaryChatBadge =>
      zh ? '在线对话 · 不改记录' : 'Online chat · Read-only';
  String get aiBoundaryChatNote => zh
      ? '发送内容会传到该模型接口；回复仅用于对话，不会修改待办或日程。'
      : 'Messages are sent to this endpoint. Replies stay in chat and never modify tasks or events.';
  String get aiBoundaryChatDataShort =>
      zh ? '仅对话，不自动改记录' : 'Chat only · never edits records';

  String get aiCompareLocalTitle => zh ? '本地规则提案' : 'Local proposals';
  String get aiCompareLocalBody => zh
      ? '始终可用 · 不联网 · 确认后才写入待办与日程'
      : 'Always available · Offline · Writes only after review';
  String get aiCompareOnlineTitle => zh ? '在线对话' : 'Online chat';
  String get aiCompareOnlineBody => zh
      ? '需开关与模型配置 · 发送至外部接口 · 仅对话不改记录'
      : 'Needs switch & model · Sends to endpoint · Never edits records';

  String aiSavedModelBadge(String modelLabel) =>
      zh ? '已保存 · $modelLabel' : 'Saved · $modelLabel';
  String aiProposalOnlineUnconfiguredNote({required bool switchEnabled}) =>
      switchEnabled
      ? (zh
            ? '已开启开关，但尚未配置模型接口。填写 Base URL、API Key 与模型后即可在线对话。'
            : 'The switch is on, but no model endpoint is configured yet. Add a base URL, API key and model to chat online.')
      : (zh
            ? '尚未配置模型接口，在线开关也未开启。配置并开启后可在线对话；本地提案始终可用。'
            : 'No model endpoint is configured and the online switch is off. Configure and turn it on to chat online; local proposals always work.');
  String aiProposalOnlineDisabledNote(String model) => zh
      ? '已保存模型「$model」，当前开关已关闭。开启后可在线对话；本地提案始终可用。'
      : 'Model “$model” is saved while online chat is off. Turn it on to chat online; local proposals always work.';
  String aiChatSavedModelHint(String model, {String? host}) {
    final targetZh = host == null ? '「$model」' : '「$model」（$host）';
    final targetEn = host == null ? '“$model”' : '“$model” ($host)';
    return zh
        ? '已保存模型配置$targetZh，开启开关后即可在线对话。'
        : 'Model $targetEn is already saved. Turn on the switch to chat online.';
  }
  String aiProposalSwitchToChat(String model) =>
      zh ? '在线已配置 · $model' : 'Online configured · $model';
  String get aiProposalSwitchToChatAction => zh ? '进入对话' : 'Open chat';

  String get aiChatRoleUser => zh ? '你' : 'You';
  String get aiChatRoleAssistant => zh ? 'AI' : 'AI';
  String get aiChatFailedHint => zh
      ? '请检查网络或 AI 设置中的模型配置，也可以重试上一条消息。'
      : 'Check your connection or model settings, or retry the last message.';
  String get aiChatExampleHint => zh
      ? '点按示例仅填入输入框，确认后再发送'
      : 'Tap an example to fill the box — nothing is sent automatically';
  String get aiProposalExampleHint => zh
      ? '点按示例仅填入，不会自动写入'
      : 'Tap an example to fill the box — nothing is written automatically';
  String get aiDraftKeptNotice => zh ? '已保留当前草稿' : 'Current draft kept';
  String get aiDraftReplaceAction => zh ? '替换' : 'Replace';
  String get aiChatSendHint =>
      zh ? '发送仅用于对话，不会修改待办或日程' : 'Replies stay in chat and never edit tasks or events';
  String get aiChatActiveModel => zh ? '已配置模型' : 'Configured model';

  List<({String label, String prompt})> get aiChatPromptItems => zh
      ? const [
          (
            label: '理清今日重点',
            prompt: '帮我理清今天最重要的 3 件事，并说明顺序理由。',
          ),
          (
            label: '拆解复杂待办',
            prompt: '帮我把「准备项目汇报」拆成 4 个可执行步骤，并估算每步耗时。',
          ),
          (
            label: '规划专注时段',
            prompt: '我有 90 分钟专注时间，适合怎么分成执行和休息段落？',
          ),
          (
            label: '起草跟进消息',
            prompt: '帮我起草一条简洁礼貌的会议跟进消息，确认下一步和截止时间。',
          ),
        ]
      : const [
          (
            label: 'Prioritize today',
            prompt: 'Help me pick the top 3 priorities for today and explain the order.',
          ),
          (
            label: 'Break down a task',
            prompt: 'Break “Prepare project presentation” into 4 concrete steps with time estimates.',
          ),
          (
            label: 'Plan a focus block',
            prompt: 'I have a 90-minute focus block. How should I split work and breaks?',
          ),
          (
            label: 'Draft a follow-up',
            prompt: 'Draft a concise, polite meeting follow-up confirming next steps and deadlines.',
          ),
        ];

  List<String> get aiProposalExamples => zh
      ? const [
          '明天下午三点写论文，提醒我提前 15 分钟',
          '下周一上午 10 点产品评审',
          '每周一早上 9 点整理周报',
        ]
      : const [
          'Write the paper tomorrow at 3pm, remind me 15 minutes before',
          'Product review next Monday at 10am',
          'Weekly report every Monday at 9am',
        ];
  String get aiHistory => zh ? '提案记录' : 'Proposal history';
  String get aiNoProposals => zh ? '还没有提案' : 'No proposals yet';
  String get aiNoProposalsBody => zh
      ? '输入一句话，例如「明天下午三点写论文，提醒我提前 15 分钟」。结果会先进入确认提案，确认后才写入。'
      : 'Type a sentence such as “Write the paper tomorrow at 3pm, remind me 15 minutes before”. Results appear for confirmation before anything is written.';
  String get aiReviewTitle => zh ? '确认提案' : 'Confirm proposal';
  String get aiApplyAll => zh ? '全部应用' : 'Apply all';
  String get aiItemSkipped => zh ? '跳过' : 'Skipped';
  String get aiItemFailed => zh ? '未写入' : 'Not written';
  String get aiItemRevoked => zh ? '已撤销' : 'Undone';
  String get aiItemApplied => zh ? '已应用' : 'Applied';
  String get aiItemNotApplied => zh ? '未应用' : 'Not applied';
  String get aiSkipItem => zh ? '不包括' : 'Exclude';
  String get aiRestoreItem => zh ? '恢复' : 'Restore';
  String get aiReviewNote => zh
      ? '逐项应用；不会静默写入。日历、时间、提醒可直接改；无法解析的目标不会猜第一条。'
      : 'Applied item by item — nothing is written silently. Calendar, time and reminder are editable; an unresolved target is never guessed.';
  String get aiFieldTitle => zh ? '标题' : 'Title';
  String get aiFieldStart => zh ? '开始' : 'Start';
  String get aiFieldEnd => zh ? '结束' : 'End';
  String get aiFieldDue => zh ? '截止' : 'Due';
  String get aiFieldPlace => zh ? '地点' : 'Place';
  String get aiFieldCalendar => zh ? '日历' : 'Calendar';
  String get aiFieldReminder => zh ? '提醒' : 'Reminder';
  String get aiFieldRepeat => zh ? '重复' : 'Repeat';
  String get aiRepeatNone => zh ? '不重复' : 'Does not repeat';
  String get aiFieldTime => zh ? '时间' : 'Time';
  String get aiFieldTarget => zh ? '目标' : 'Target';
  String get aiReminderNone => zh ? '无' : 'None';
  String aiReminderMinutes(int minutes) =>
      zh ? '提前 $minutes 分钟' : '$minutes min before';
  String get aiTitleEmpty => zh
      ? '标题不能为空；请填写标题，或点右侧 × 去掉这一项。'
      : 'A title is required — fill it in, or remove the item with ×.';
  String get aiTimeNeedsClock => zh
      ? '定时日程的开始需要具体时刻；只有全天日程可以只写日期。'
      : 'A timed event needs a clock on the start; only an all-day event may carry a date alone.';
  String get aiEndNeedsClock =>
      zh ? '定时日程的结束需要具体时刻。' : 'A timed event needs a clock on the end.';
  String get aiEndBeforeStart =>
      zh ? '结束需要晚于开始。' : 'The end must be after the start.';
  String get aiDueInvalid => zh
      ? '截止需要包含真实日期，例如「2026-12-10」或「明天 18:00」；无截止请填「无」。'
      : 'A due needs a real date, e.g. “2026-12-10” or “tomorrow 18:00”; type “none” to clear it.';
  String get aiAllocInvalid => zh
      ? '计划时间无法解析；请填写如「2026-12-01 09:00–10:00」。'
      : 'Could not read the plan time; use “2026-12-01 09:00–10:00”.';
  String get aiAllocNeedsOccurrence =>
      zh ? '这是重复待办，请选择这一次的日期。' : 'This repeats — choose which occurrence.';
  String get aiChooseOccurrence => zh ? '选择日期…' : 'Choose a date…';
  String aiOccurrenceChosen(String date) => zh ? '已选 $date' : 'Chosen $date';
  String get aiOccurrenceNone => zh ? '还没有选择这一次' : 'No occurrence chosen yet';
  String aiApplied(int count, int skipped) => skipped > 0
      ? (zh
            ? '已应用 $count 项提案（跳过 $skipped 项）'
            : 'Applied $count items ($skipped skipped)')
      : (zh ? '已应用 $count 项提案' : 'Applied $count items');
  String get aiNothingApplied => zh ? '没有可应用的内容' : 'Nothing to apply';
  String aiSomeFailed(String first) =>
      zh ? '有未写入的项：$first' : 'Some items were not written: $first';
  String get aiUndoThis => zh ? '撤销本次' : 'Undo';
  String get aiUndone => zh ? '已撤销本次提案' : 'Proposal undone';
  String get aiUndoTouched => zh
      ? '这次提案创建的内容之后已有修改；撤销会覆盖新工作，因此不再可用'
      : 'The proposal’s output has been edited since; undoing would overwrite newer work, so it is no longer available';
  String get aiUndoGone =>
      zh ? '对应记录已不在最近历史中' : 'That record has left the recent history';
  String get aiUndoIdentityChanged => zh
      ? '数据已发生变化，无法撤销'
      : 'Data has changed, so this cannot be undone.';
  String get aiUnnamed => zh ? '未命名事项' : 'Untitled';
  String get aiKindEvent => zh ? '日程' : 'Event';
  String get aiKindTodoDue => zh ? '待办·截止' : 'To-do · due';
  String get aiKindReminder => zh ? '提醒' : 'Reminder';
  String get aiKindArrange => zh ? '安排' : 'Schedule';
  String get aiKindUnparsed => zh ? '无法解析' : 'Unparsed';
  String get aiReminderNoTarget => zh
      ? '想为哪条待办加提醒？没有找到匹配的待办，也没有带具体时刻的目标；请先指定带时刻的待办，或改用指定日期时间的提醒。'
      : 'Which to-do should be reminded? No matching to-do with a clock time was found; pick one with a time or set a specific date and time.';
  String get aiUnparsed => zh
      ? '没有找到匹配的待办，也没有识别到日期；请写明日期，或在下方选择目标对象。'
      : 'No matching to-do and no date were found. Name a date, or pick a target below.';
  String aiReminderText(String title, int minutes) => zh
      ? '为「$title」加提醒：提前 $minutes 分钟'
      : 'Add a reminder to “$title”: $minutes min before';
  String aiArrangeText(
    String title,
    String date,
    String start,
    String end,
  ) => zh
      ? '为「$title」安排到 $date $start–$end（不改截止，不动已有计划）'
      : 'Schedule “$title” for $date $start–$end (due and existing plans untouched)';
  String aiArrangeNoSlot(String title) => zh
      ? '「$title」当天没有空闲时段，未生成安排。'
      : '“$title” has no free slot that day; no plan was proposed.';
  String get aiSlotBusy => zh
      ? '计划时段已被占用，未写入。'
      : 'That time slot is already busy; nothing was written.';
  String aiDescribeEvent(
    String title,
    String date,
    String start,
    String end,
    String tail, {
    String? repeat,
  }) {
    final cadence = repeat == null
        ? ''
        : (zh ? ' · 重复 $repeat' : ' · repeats $repeat');
    return zh
        ? '创建日程「$title」 $date $start–$end$cadence · $tail'
        : 'Create event “$title” $date $start–$end$cadence · $tail';
  }
  String aiDescribeTodo(
    String title,
    String due,
    String calendar, {
    String? repeat,
  }) {
    if (zh) {
      final tail = repeat == null ? '' : ' · 重复 $repeat';
      return '创建待办「$title」 截止 $due$tail · $calendar';
    }
    final tail = repeat == null ? '' : ' · repeats $repeat';
    return 'Create to-do “$title” due $due$tail · $calendar';
  }
  String get aiNoCalendar =>
      zh ? '还没有日历，无法写入。' : 'No calendar to write into yet.';
  String aiReminderNeedsTime(String title) => zh
      ? '「$title」没有具体截止时刻，未写入相对提前提醒；可改为指定时间。'
      : '“$title” has no due time, so the advance reminder was not written; pick a specific time instead.';
  String get aiEventInvalid => zh
      ? '日程的开始或结束无效，未写入。'
      : 'The event start or end is invalid; nothing was written.';
  String get aiAllocationInvalid => zh
      ? '计划时间区间无效，未写入。'
      : 'The plan interval is invalid; nothing was written.';
  String aiTargetGone(String title) => zh
      ? '「$title」：目标待办已不存在，未写入。'
      : '“$title”: the target to-do is gone; nothing was written.';
  String aiTargetDone(String title) => zh
      ? '「$title」已完成，不能安排。'
      : '“$title” is finished and cannot be scheduled.';
  String aiOccurrenceRequired(String title) => zh
      ? '「$title」是重复待办；请先在确认提案中选择本次日期，未写入。'
      : '“$title” repeats; choose which occurrence to confirm first — nothing was written.';
  String aiOccurrenceInvalid(String title) => zh
      ? '「$title」选中的日期已不在该重复系列中，请重新选择本次。'
      : 'The chosen date is no longer part of “$title”; choose again.';
  String get aiReminderInvalid => zh
      ? '提醒缺少目标或提前量，未写入。'
      : 'The reminder is missing a target or lead time; nothing was written.';
  String aiReminderNoDue(String title) => zh
      ? '「$title」没有截止时间，无法换算提醒，未写入。'
      : '“$title” has no due, so the reminder cannot be computed; nothing was written.';
  String aiReminderDateOnly(String title) => zh
      ? '「$title」的截止只有日期、没有时刻；可改为指定时间提醒。'
      : '“$title” has a due date without a time; pick a specific time reminder instead.';
}
