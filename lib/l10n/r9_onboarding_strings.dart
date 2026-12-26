import 'dart:ui' show Locale;

/// R12 B3.5 first-run onboarding copy, in Simplified Chinese and English.
///
/// Three lightweight pages: what Today shows, how to create quickly (including
/// L0 / widget entry points), and local-first data with optional sync. No page
/// asks for a permission.
class R9OnboardingStrings {
  const R9OnboardingStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get skip => _t('跳过', 'Skip');
  String get next => _t('下一步', 'Next');
  String get start => _t('开始使用', 'Get started');
  String pageCount(int index, int total) =>
      _t('第 ${index + 1} 页，共 $total 页', 'Page ${index + 1} of $total');

  String get todayTitle => _t('今天，一眼看清', 'Today at a glance');
  String get todayBody => _t(
    '打开就是今天的安排：到期的待办、安排到今天的任务和日程都在这里。点按圆圈即可完成，拖动可以改期。',
    'Open the app and see today: due to-dos, tasks planned for today and events all in one place. Tap a circle to complete, drag to reschedule.',
  );

  String get createTitle => _t('随时记下一件事', 'Capture in a second');
  String get createBody => _t(
    '点 ＋、按 N 新建；桌面按 Ctrl+Shift+Space 或点托盘「速记」呼出小窗，手机可从桌面小组件的 ＋ 直接记录。输入「明天下午三点」这类时间会自动识别为截止时间。',
    'Tap + or press N to create. On desktop press Ctrl+Shift+Space or use the tray’s Quick capture; on mobile the home widget’s + records directly. Phrases like “tomorrow at 3pm” are recognised as a due time.',
  );

  String get syncTitle => _t('数据在你手里', 'Your data stays yours');
  String get syncBody => _t(
    '数据默认只保存在这台设备上，离线也能用。需要跨设备同步时，到「我的 → 账号与同步」登录你自己搭建的 DaySpark 服务器。',
    'Data lives on this device by default and works offline. To sync across devices, sign in to your own DaySpark server under Me → Account & sync.',
  );
}
