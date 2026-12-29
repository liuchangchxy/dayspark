import 'dart:ui' show Locale;

/// R12 #5 privacy lock copy: lock screen, settings flow, notification masking
/// and locked widget placeholders, in Simplified Chinese and English.
///
/// Kept context-free so the provider, background notification isolate and
/// home-widget snapshot writer can resolve it without a BuildContext.
class R9PrivacyStrings {
  const R9PrivacyStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  // -------------------------------------------------------------- lock zone

  String get lockScreenTitle => _t('DaySpark 已锁定', 'DaySpark is locked');
  String get lockScreenHint => _t('输入 PIN 码解锁', 'Enter your PIN to unlock');
  String get pinLabel => _t('PIN 码', 'PIN');
  String get pinEnter => _t('解锁', 'Unlock');
  String get pinDelete => _t('删除', 'Delete');
  String get biometricUnlock => _t('使用生物识别解锁', 'Unlock with biometrics');
  String get biometricReason => _t('解锁 DaySpark', 'Unlock DaySpark');
  String get wrongPin => _t('PIN 码错误，请重试', 'Incorrect PIN. Try again.');
  String get biometricFailed => _t(
    '生物识别未通过，请使用 PIN 码解锁',
    'Biometric authentication failed. Use your PIN.',
  );
  String get biometricUnavailable => _t(
    '当前设备不支持生物识别',
    'Biometrics are not available on this device',
  );
  String get appSwitcherTitle => _t('DaySpark 已锁定', 'DaySpark is locked');
  String get appSwitcherHint => _t('内容已隐藏', 'Content hidden');

  // ---------------------------------------------------------- notifications

  String get notificationLockedTitle => _t('DaySpark 提醒', 'DaySpark reminder');
  String get notificationLockedBody => _t(
    '你有新提醒，解锁后查看',
    'You have a reminder. Unlock to view.',
  );

  // ---------------------------------------------------------------- widget

  String get widgetLocked => _t('已锁定', 'Locked');
  String get widgetLockedHint => _t('打开应用解锁', 'Open the app to unlock');

  // -------------------------------------------------------------- settings

  String get privacyTitle => _t('隐私锁', 'Privacy lock');
  String get privacyIntro => _t(
    '开启后，启动应用或从后台返回时都需要先解锁。锁定时通知与桌面小组件不会显示事项内容。',
    'When on, opening the app or returning from the background requires unlocking first. Notifications and home widgets hide todo content while locked.',
  );
  String get privacyLockToggle => _t('应用隐私锁', 'App privacy lock');
  String get privacyLockToggleDesc => _t(
    '使用 PIN 码锁定应用，可同时开启生物识别解锁。',
    'Lock the app with a PIN. You can also enable biometric unlock.',
  );
  String get setPinTitle => _t('设置 PIN 码', 'Set PIN');
  String get setPinSubtitle => _t(
    '请输入 4–8 位数字。',
    'Enter 4–8 digits.',
  );
  String get pinNewLabel => _t('新 PIN 码', 'New PIN');
  String get pinConfirmLabel => _t('确认 PIN 码', 'Confirm PIN');
  String get pinCurrentLabel => _t('当前 PIN 码', 'Current PIN');
  String get pinFormatError => _t(
    'PIN 码需为 4–8 位数字',
    'PIN must be 4–8 digits',
  );
  String get pinMismatchError => _t(
    '两次输入的 PIN 码不一致',
    'PINs do not match',
  );
  String get pinSameAsCurrent => _t(
    '新 PIN 码不能与当前 PIN 码相同',
    'The new PIN must be different from the current PIN',
  );
  String get lockNow => _t('立即锁定', 'Lock now');
  String get lockNowDesc => _t(
    '立刻锁定应用并显示解锁界面；需要输入 PIN 码或使用生物识别解锁。',
    'Lock the app immediately and show the unlock screen; your PIN or biometrics unlock it.',
  );
  String get pinChanged => _t('PIN 码已更新', 'PIN updated');
  String get privacyEnabled => _t('隐私锁已开启', 'Privacy lock turned on');
  String get privacyDisabled => _t('隐私锁已关闭', 'Privacy lock turned off');
  String get enableBiometricTitle => _t(
    '开启生物识别解锁？',
    'Enable biometric unlock?',
  );
  String get enableBiometricBody => _t(
    '可用指纹或面容快速解锁，仍可使用 PIN 码。',
    'Use fingerprint or face unlock for faster access. Your PIN still works.',
  );
  String get enable => _t('开启', 'Enable');
  String get notNow => _t('暂不开启', 'Not now');
  String get biometricToggle => _t('生物识别解锁', 'Biometric unlock');
  String get biometricToggleDesc => _t(
    '使用系统指纹或面容解锁。',
    'Use system fingerprint or face unlock.',
  );
  String get biometricUnsupported => _t(
    '此设备不支持生物识别。',
    'Biometrics are not available on this device.',
  );
  String get changePin => _t('修改 PIN 码', 'Change PIN');
  String get changePinDesc => _t(
    '需要先验证当前 PIN 码。',
    'Requires your current PIN.',
  );
  String get disableLock => _t('关闭隐私锁', 'Turn off privacy lock');
  String get disableLockDesc => _t(
    '需要验证 PIN 码；关闭后清除已保存的 PIN 与生物识别设置。',
    'Requires your PIN. Saved PIN and biometric settings are cleared.',
  );
  String get verifyPinTitle => _t('验证 PIN 码', 'Verify PIN');
  String get verify => _t('验证', 'Verify');
  String get biometricEnabledToast => _t(
    '生物识别解锁已开启',
    'Biometric unlock turned on',
  );
  String get biometricDisabledToast => _t(
    '生物识别解锁已关闭',
    'Biometric unlock turned off',
  );
  String get privacyNote => _t(
    '锁定时遮盖切换界面与桌面小组件，Android 同时禁止截屏。通知隐藏内容但保留「完成 / 稍后」操作。',
    'Hides app switcher and widget content while locked; Android blocks screenshots. Notifications stay generic with actions.',
  );
}
