import 'dart:ui' show Locale;

import '../domain/providers/shortcuts_provider.dart';

/// R12 P3 keyboard shortcut settings copy, in Simplified Chinese and English.
///
/// A standalone table (like [R9PrivacyStrings]) so the settings page, the
/// Search footer and the composer-bar hint can all resolve the same wording
/// without duplicating literals.
class R9ShortcutStrings {
  const R9ShortcutStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get title => _t('键盘快捷键', 'Keyboard shortcuts');
  String get intro => _t(
    '自定义桌面端应用内快捷键。修改后自动保存并立即生效。',
    'Customize the in-app desktop shortcuts. Changes save automatically and take effect immediately.',
  );
  String get section => _t('应用内快捷键', 'In-app shortcuts');
  String get generalNote => _t(
    '自定义新建、搜索与关闭等应用内快捷键。',
    'Customize the in-app shortcuts for creating, searching and closing.',
  );
  String get open => _t('编辑快捷键', 'Edit shortcuts');
  String get note => _t(
    '快捷键只保存在本机，不随账号同步。输入框聚焦时不会触发新建与搜索快捷键；关闭与取消快捷键在输入时仍然有效。',
    'Shortcuts are stored on this device only and are not synced with your account. Creation and search shortcuts never fire while a text field is focused; the close shortcut still works while typing.',
  );
  String get change => _t('修改', 'Change');
  String get recording => _t('按下按键…', 'Press keys…');
  String get recordingHint => _t('按 Esc 取消', 'Press Esc to cancel');
  String get reset => _t('恢复默认', 'Reset to defaults');
  String get resetDone => _t('已恢复默认快捷键。', 'Shortcuts reset to defaults.');
  String get customizedBadge => _t('已自定义', 'Customized');
  String get unsupportedKey => _t(
    '这个按键不能用作快捷键，请换一个。',
    'That key cannot be used as a shortcut. Try another.',
  );
  String get needsModifier => _t(
    '该操作需要包含 Ctrl 或 Alt 的组合键。',
    'This action needs a combination with Ctrl or Alt.',
  );
  String get reservedKey => _t(
    'Esc 保留给「关闭 / 取消」，请换一个按键。',
    'Esc is reserved for Close / dismiss. Choose another key.',
  );
  String conflict(String other) => _t(
    '该组合已被「$other」占用，请换一个组合，或按 Esc 取消。',
    'That combination is already used by “$other”. Try another, or press Esc to cancel.',
  );
  String actionLabel(ShortcutAction action) => switch (action) {
    ShortcutAction.newTodo => _t('新建待办', 'New to-do'),
    ShortcutAction.newEvent => _t('新建日程', 'New event'),
    ShortcutAction.search => _t('全局搜索', 'Search'),
    ShortcutAction.close => _t('关闭 / 取消', 'Close / dismiss'),
  };
  String actionDescription(ShortcutAction action) => switch (action) {
    ShortcutAction.newTodo => _t(
      '在待办或今天页新建待办；在日历页新建日程。',
      'Create a to-do on Today or To-dos, or an event on Calendar.',
    ),
    ShortcutAction.newEvent => _t(
      '在任何工作区新建日程。',
      'Create an event from any workspace view.',
    ),
    ShortcutAction.search => _t(
      '打开或关闭全局搜索面板。',
      'Open or close the global search panel.',
    ),
    ShortcutAction.close => _t(
      '关闭浮层、详情、输入面板，或取消当前操作。',
      'Close an overlay, detail or composer, or cancel the current action.',
    ),
  };

  /// Message for a binding rejected by [validateShortcutBinding].
  String issue(ShortcutBindingIssue issue) => switch (issue) {
    ShortcutBindingIssue.unsupportedKey => unsupportedKey,
    ShortcutBindingIssue.needsModifier => needsModifier,
    ShortcutBindingIssue.reservedKey => reservedKey,
  };

  /// Search footer tip for the configured close binding, e.g. `Esc 关闭`.
  String closeTip(String bindingLabel) =>
      _t('$bindingLabel 关闭', '$bindingLabel closes');

  /// Search footer tip for the configured search binding, e.g. `Ctrl+K 全局搜索`.
  String searchTip(String bindingLabel) =>
      _t('$bindingLabel 全局搜索', '$bindingLabel global search');

  /// Composer-bar hint for the configured new-to-do binding.
  String newShortcutTip(String bindingLabel) =>
      _t('按 $bindingLabel 新建', 'Press $bindingLabel to create');
}
