import 'dart:ui' show Locale;

/// Read-only system calendar page copy (Simplified Chinese and English).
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
    '只读显示，不写入系统日历；外部日程只在本机展示，不进入同步。',
    'Read-only. External events stay on this device and are never synced.',
  );
  String account(String name) => _t('账户：$name', 'Account: $name');
}
