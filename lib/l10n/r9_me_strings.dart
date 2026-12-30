import 'r9_settings_strings.dart';

/// The 我的 hub's grouping and captions (me.js `ME_GROUPS`).
///
/// The hub is a *directory*, not a settings list: every entry opens its own
/// sub-page and shows one live value so the hub itself answers "what is my
/// state right now" without a tap.
extension R9MeStrings on R9SettingsStrings {
  String get meTitle => tr('我的', 'Me');
  String get meAccountGroup => tr('账号与服务', 'Account & services');
  String get meManageGroup => tr('管理', 'Manage');
  String get mePersonalizeGroup => tr('个性化', 'Personalization');
  String get mePrefsGroup => tr('偏好', 'Preferences');
  String get meDataGroup => tr('数据与应用', 'Data & app');

  String get meNotSignedIn => tr('未登录', 'Not signed in');
  String get meLocalAccount => tr('已登录', 'Signed in');

  String get meEntryAccount => tr('同步', 'Sync');
  String get meEntryAi => tr('AI 助手', 'AI assistant');
  String get meEntryStats => tr('统计与复盘', 'Review & stats');
  String get meStatsValue => tr('完成率与趋势', 'Rate & trends');
  String get meEntrySystemCalendar => tr('系统日历', 'System calendars');
  String get meSystemCalendarValue => tr('叠加与同步', 'Overlay & sync');
  String get meEntryCalendar => tr('日历', 'Calendars');
  String get meEntryTags => tr('标签', 'Tags');
  String get meEntryTemplates => tr('待办模板', 'Todo templates');
  String get meEntryRecurring => tr('重复管理', 'Repeating items');
  String get meRecurringValue => tr('活跃 · 已暂停', 'Active · paused');
  String get meEntryTrash => tr('回收站', 'Trash');
  String get meEntryGeneral => tr('通用', 'General');
  String get meGeneralLabel => tr('语言 · 启动页', 'Language · start page');
  String get meEntryAppearance => tr('外观', 'Appearance');
  String get meEntryTodo => tr('待办', 'Todos');
  String get meEntryNotify => tr('通知与响铃', 'Notifications & ringing');
  String get meEntryPrivacyLock => tr('隐私锁', 'Privacy lock');
  String get mePrivacyOn => tr('已开启', 'On');
  String get mePrivacyOff => tr('已关闭', 'Off');
  String get meEntryData => tr('数据', 'Data');
  String get meEntryAbout => tr('关于', 'About');

  // Mirrors R9AiStrings.aiStatusOnline* using Localizations.localeOf(context)
  // so the Me hub and AI page report the same five online states without
  // claiming live connectivity.
  String get meAiEnabled => tr('在线已启用', 'Online enabled');
  String get meAiNeedConfig => tr('在线未配置', 'Online not configured');
  String get meAiOff => tr('在线已关闭', 'Online off');
  String get meAiLoading => tr('正在检查在线状态…', 'Checking online status…');
  String get meAiError => tr('在线状态读取失败', 'Online status unavailable');
  String meCount(int count) =>
      tr('$count 个', '$count');
  String meItems(int count) => tr('$count 项', '$count');
  String get meShowDone => tr('显示已完成', 'Completed shown');
  String get meHideDone => tr('隐藏已完成', 'Completed hidden');
  String get meNotifyLabel => tr('提醒 · 响铃', 'Reminders · ringing');
  String get meDataLabel => tr('ICS · 备份', 'ICS · Backup');
  String get meAboutLabel => tr('版本与许可', 'Version & licences');
  String get meHubNote => tr(
    '每个入口都会打开对应的设置页。',
    'Each entry opens its own settings page.',
  );
}
