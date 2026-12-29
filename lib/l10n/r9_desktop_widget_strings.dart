import 'dart:ui' show Locale;

/// Copy for the Windows desktop floating widget (桌面悬浮窗) and its setting.
///
/// A standalone table like [R9ShortcutStrings] so the settings entry, the
/// widget window (a separate Flutter engine) and the tests resolve the same
/// wording without touching the shared ARB files.
class R9DesktopWidgetStrings {
  const R9DesktopWidgetStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get section => _t('桌面小组件', 'Desktop widget');
  String get toggle => _t('显示桌面悬浮窗', 'Show desktop widget');
  String get toggleDesc => _t(
    '在桌面上固定一个待办悬浮窗，可直接完成待办和快速添加。',
    'Pin a to-do panel on the desktop to complete tasks and quick-add new ones.',
  );
  String get note => _t(
    '悬浮窗只保存在本机，不随账号同步。最多 3 个悬浮窗，各自记住位置、尺寸和置顶状态；启用隐私锁时悬浮窗只显示锁定占位。',
    'Panels are stored on this device only. Up to three panels are kept, each remembering its own position, size and pin state; with the privacy lock on they show only a locked placeholder.',
  );
  String get addInstance => _t('添加悬浮窗', 'Add panel');
  String get instanceLimit => _t('已达 3 个上限', 'All 3 panels added');
  String get showInstance => _t('显示悬浮窗', 'Show panel');
  String get hideInstance => _t('隐藏悬浮窗', 'Hide panel');
  String get removeInstance => _t('移除悬浮窗', 'Remove panel');
  String get removeInstanceTitle => _t('移除这个悬浮窗？', 'Remove this panel?');
  String get removeInstanceBody => _t(
    '移除后这个悬浮窗关闭，并忘记它的位置、尺寸与置顶状态，不能撤销。待办数据不受影响。',
    'The panel closes and its position, size and pin state are forgotten. This cannot be undone; your to-dos are not affected.',
  );
  String get disabledHint => _t(
    '请先打开上方「显示桌面悬浮窗」总开关。',
    'Turn on “Show desktop widget” above first.',
  );

  String instanceLabel(int number) =>
      _t('悬浮窗 $number', 'Panel $number');

  String get title => _t('今日待办', 'Today');
  String get overdue => _t('已逾期', 'Overdue');
  String get completed => _t('今日完成', 'Done today');
  String get empty => _t('今天没有待办', 'Nothing due today');
  String get emptyHint => _t(
    '在下方输入，回车添加到今天',
    'Type below and press Enter to add for today',
  );
  String get quickAddHint => _t('添加今天的待办… #标签', 'Add a to-do for today… #tag');
  String get add => _t('添加', 'Add');
  String get addFailed => _t('添加失败，请重试', 'Could not add. Try again.');
  String get toggleFailed => _t('操作失败，请重试', 'Could not update. Try again.');
  String get locked => _t('已锁定', 'Locked');
  String get lockedHint => _t(
    '打开 DaySpark 解锁后查看',
    'Open DaySpark to unlock',
  );
  String get openApp => _t('打开 DaySpark', 'Open DaySpark');
  String get pin => _t('置顶', 'Pin on top');
  String get unpin => _t('取消置顶', 'Unpin');
  String get hide => _t('隐藏悬浮窗', 'Hide widget');
  String get resizeHint => _t('拖动调整大小', 'Drag to resize');
  String get dragHint => _t('拖动移动窗口', 'Drag to move');

  String completeTask(String summary) =>
      _t('完成 $summary', 'Complete $summary');
  String uncompleteTask(String summary) =>
      _t('取消完成 $summary', 'Mark $summary incomplete');
  String overdueDays(int days) =>
      _t('逾期 $days 天', 'Overdue $days d');
}
