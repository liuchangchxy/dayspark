import 'dart:ui' show Locale;

import '../core/utils/voice_target.dart';

/// Chinese/English copy for the system-keyboard voice-input hint on the L0
/// capture and L1/L2 composer title fields.
///
/// DaySpark does not ship speech recognition. The copy only tells the user
/// which built-in keyboard/dictation entry the current platform provides and
/// states that the app neither records nor uploads audio.
class R9VoiceStrings {
  const R9VoiceStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  String get voiceInput => _t('语音输入', 'Voice input');

  String get gotIt => _t('知道了', 'Got it');

  String voiceHintFor(R9VoiceTarget target) => switch (target) {
    R9VoiceTarget.android => _t(
      '用系统键盘语音输入：点键盘上的麦克风键即可说话转文字。DaySpark 不录音、不上传语音。',
      'Voice input with your keyboard: tap the microphone key on Gboard or your keyboard and speak. DaySpark never records or uploads audio.',
    ),
    R9VoiceTarget.iOS => _t(
      '用系统键盘语音输入：点键盘上的麦克风键启用听写。DaySpark 不录音、不上传语音。',
      'Voice input with your keyboard: tap the microphone key on the keyboard to start dictation. DaySpark never records or uploads audio.',
    ),
    R9VoiceTarget.windows => _t(
      '用 Windows 语音输入：按 Win + H 开始说话转文字。DaySpark 不录音、不上传语音。',
      'Use Windows voice typing: press Win + H and start speaking. DaySpark never records or uploads audio.',
    ),
    R9VoiceTarget.macOS => _t(
      '用系统听写：连按两次 Fn（或地球仪）键开始听写，也可在「系统设置 › 键盘 › 听写」中开启。DaySpark 不录音、不上传语音。',
      'Use system dictation: press Fn (or Globe) twice to start dictating, or turn it on in System Settings › Keyboard › Dictation. DaySpark never records or uploads audio.',
    ),
    R9VoiceTarget.linux => _t(
      '用系统输入法的语音输入（如 fcitx5 语音输入）在输入框中口述。DaySpark 不录音、不上传语音。',
      'Use your input method’s voice input (for example fcitx5 speech input) to dictate into the field. DaySpark never records or uploads audio.',
    ),
    R9VoiceTarget.web => _t(
      '网页版不直接录音：请用浏览器或操作系统自带的语音输入在输入框中口述。',
      'The web app does not record audio: use your browser or operating system voice input to dictate into the field.',
    ),
    R9VoiceTarget.other => _t(
      '用系统自带的语音输入或听写在输入框中口述。DaySpark 不录音、不上传语音。',
      'Use your system’s built-in voice input or dictation to type into the field. DaySpark never records or uploads audio.',
    ),
  };
}
