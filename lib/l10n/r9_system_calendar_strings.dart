import 'dart:ui' show Locale;

/// Read-only system calendar page copy (Simplified Chinese and English).
/// Title prefix for todo-allocation copies written to the system calendar.
String r9SystemCalendarTodoPrefix(Locale locale) =>
    locale.languageCode == 'zh' ? '待办：' : 'Todo: ';

/// Notes line marking a todo-allocation copy written to the system calendar.
String r9SystemCalendarTodoSourceLine(Locale locale) => locale.languageCode == 'zh'
    ? '来自 DaySpark 待办安排'
    : 'Scheduled from DaySpark';

class R9SystemCalendarStrings {
  const R9SystemCalendarStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get title => _t('系统日历', 'System calendars');
  String get loading => _t('正在读取系统日历…', 'Reading system calendars…');
  String get retry => _t('重试', 'Retry');
  String get grantAccess => _t('允许只读访问', 'Allow read-only access');
  String get unsupportedTitle => _t('当前平台不支持', 'Not available here');
  String get unsupportedBody => _t(
    '系统日历只支持 Android 与 iOS。桌面和网页端继续使用 DaySpark 自己的日历。',
    'System calendars are available on Android and iOS only. Desktop and web keep using DaySpark calendars.',
  );
  String get notDeterminedTitle => _t('读取系统日历', 'Read system calendars');
  String get notDeterminedBody => _t(
    '允许后，DaySpark 会只读显示系统日历里的会议和日程，不会修改或删除它们。',
    'Once allowed, DaySpark shows meetings and events from your system calendars read-only. It never edits or deletes them.',
  );
  String get deniedTitle => _t('没有日历读取权限', 'Calendar permission denied');
  String get deniedBody => _t(
    '请在系统设置中允许 DaySpark 读取日历，然后回到这里重试。',
    'Allow DaySpark to read calendars in system settings, then retry here.',
  );
  String get calendarsTitle => _t('显示的日历', 'Calendars shown');
  String get noCalendars => _t('系统里还没有日历。', 'No system calendars found.');
  String get eventsTitle => _t('未来 7 天', 'Next 7 days');
  String get noEvents => _t('未来 7 天没有外部日程。', 'No external events in the next 7 days.');
  String get allDay => _t('全天', 'All day');
  String get untitled => _t('未命名日程', 'Untitled event');
  String get readOnlyNote => _t(
    '外部系统日历只读显示；只有开启双向同步后，DaySpark 才写入专用的 DaySpark 本地日历，不改动其他系统日历。外部日程只在本机展示，不进入 DaySpark 同步。',
    'External system calendars stay read-only. Only with two-way sync on does DaySpark write to its dedicated local DaySpark calendar; other system calendars are never touched. External events stay on this device and are never synced by DaySpark.',
  );
  String account(String name) => _t('账户：$name', 'Account: $name');

  String get syncTitle => _t('双向同步', 'Two-way sync');
  String get syncDesc => _t(
    '把尚未结束的日程和有效的待办安排写入专用的本地“DaySpark”系统日历，并在系统日历里修改或删除后同步回来。只写入这个专用日历。',
    'Mirrors upcoming events and active todo plans into the dedicated local “DaySpark” system calendar, and syncs edits or deletions made there back. Only that dedicated calendar is written.',
  );
  String get syncSwitchLabel => _t('写入系统日历', 'Write to system calendar');
  String get grantWrite => _t('允许日历写入权限', 'Allow calendar write access');
  String get writePermissionMissing => _t(
    '需要日历读取和写入权限才能开启双向同步。',
    'Calendar read and write access is required for two-way sync.',
  );
  String get syncing => _t('正在同步…', 'Syncing…');
  String lastSynced(String time) => _t('上次同步：$time', 'Last synced: $time');
  String get syncNeedsPermission => _t(
    '缺少日历写入权限，同步尚未进行。',
    'Calendar write permission is missing; sync has not run.',
  );
  String get syncCalendarFailed => _t(
    '无法创建或找到专用 DaySpark 日历，请重试。',
    'Could not create or find the dedicated DaySpark calendar. Please retry.',
  );
  String get syncUnsupported => _t(
    '当前平台不支持写入系统日历。',
    'Writing to the system calendar is not available here.',
  );
  String get syncGenericFailed => _t(
    '同步失败，可重试。',
    'Sync failed. You can retry.',
  );
  String get modeTitle => _t('回写规则', 'Write-back rule');
  String get modeSourceOfTruth => _t('以系统为准', 'System wins');
  String get modeSourceOfTruthDesc => _t(
    '系统日历里修改或删除后，自动同步回 DaySpark。',
    'Changes or deletions in the system calendar flow back to DaySpark automatically.',
  );
  String get modeWriteOnly => _t('只写不读回', 'Write only');
  String get modeWriteOnlyDesc => _t(
    '只把 DaySpark 写入系统日历；系统端改动被忽略，下次保存时覆盖。',
    'Only DaySpark writes to the system calendar; system-side changes are ignored and overwritten on the next save.',
  );
  String get modeAskOnConflict => _t('冲突时询问', 'Ask on conflict');
  String get modeAskOnConflictDesc => _t(
    '两边自上次同步后都改过同一事项时，由你选择保留 DaySpark 还是系统。',
    'When both sides changed the same item since the last sync, you choose whether DaySpark or the system version wins.',
  );
  String get failuresTitle => _t('同步失败的项目', 'Items that failed to sync');
  String get conflictSystemDeleted => _t('系统日历中已删除', 'Deleted in the system calendar');
  String get conflictLocalDeleted => _t('DaySpark 中已删除', 'Deleted in DaySpark');
  String get keepDaySpark => _t('保留 DaySpark', 'Keep DaySpark');
  String get keepSystem => _t('保留系统', 'Keep system');
  String get keepAllDaySpark => _t('全部保留 DaySpark', 'Keep all DaySpark');
  String get keepAllSystem => _t('全部保留系统', 'Keep all system');
  String conflictsTitle(int count) => _t('待处理冲突（$count）', 'Conflicts ($count)');
  String systemVersion(String title) => _t('系统：$title', 'System: $title');
  String localVersion(String title) => _t('DaySpark：$title', 'DaySpark: $title');
  String get cleanupAction =>
      _t('移除系统日历里的 DaySpark 日历', 'Remove DaySpark calendar');
  String get cleanupConfirmTitle => _t('移除 DaySpark 系统日历？', 'Remove the DaySpark system calendar?');
  String get cleanupConfirmBody => _t(
    '会删除系统日历里的专用 DaySpark 日历和其中的副本，并关闭双向同步。DaySpark 自己的日程和待办不会被删除。',
    'This deletes the dedicated DaySpark calendar and its copies from the system calendar and turns two-way sync off. DaySpark’s own events and todos are not deleted.',
  );
  String get cleanupDone => _t('已移除系统日历里的 DaySpark 日历', 'Removed the DaySpark system calendar');
  String get cleanupFailed => _t('移除失败，请重试', 'Could not remove it. Please retry');
  String get cancel => _t('取消', 'Cancel');
  String get remove => _t('移除', 'Remove');
}
