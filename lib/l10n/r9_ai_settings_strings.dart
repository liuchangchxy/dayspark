import 'dart:ui' show Locale;

/// User-visible copy for the R9 AI settings state machine, in Simplified
/// Chinese and English.
///
/// Kept in its own `l10n/r9_*.dart` file so the AI settings redesign does not
/// touch `r9_ai_strings.dart` (the AI proposal surface) or duplicate generic
/// settings keys in `r9_settings_strings.dart`.
class R9AiSettingsStrings {
  const R9AiSettingsStrings(this.locale);

  final Locale locale;

  bool get _en => locale.languageCode == 'en';

  String _t(String zh, String en) => _en ? en : zh;

  /// Compact overview shown once a configuration is saved.
  String get overviewTitle => _t('已保存配置', 'Saved configuration');
  String get overviewSubtitle =>
      _t('配置仅保存在本机，保存不代表接口已连通。', 'Stored on this device only; saving does not mean the endpoint is reachable.');
  String get overviewProvider => _t('提供方', 'Provider');
  String get overviewEndpoint => _t('接口地址', 'Endpoint');
  String get overviewModel => _t('模型', 'Model');
  String get overviewKey => _t('API Key', 'API key');
  String get keySaved => _t('已保存（不显示）', 'Saved (hidden)');
  String get notConnected => _t('未验证连通', 'Connection not verified');
  String get savedOn => _t('本机已保存', 'Saved on device');
  String get statusEnabled => _t('在线已开启', 'Online on');
  String get statusDisabled => _t('在线已关闭', 'Online off');
  String get statusOffNote => _t(
    '开关关闭时不会发起在线请求；本地规则提案始终可用。',
    'No online requests are made while off; local rule proposals always work.',
  );

  /// Actions on the overview and editor.
  String get editConfig => _t('编辑配置', 'Edit configuration');
  String get newConfig => _t('填写配置', 'Add configuration');
  String get cancelEdit => _t('取消编辑', 'Cancel editing');
  String get verify => _t('验证连接', 'Verify connection');
  String get verifying => _t('验证中…', 'Verifying…');
  String get verifySuccess =>
      _t('模型列表响应成功，可用模型：', 'Model list response succeeded. Available models: ');
  String get verifyEmpty => _t(
    '模型列表响应成功，但该接口没有返回模型。',
    'Model list response succeeded, but the endpoint returned no models.',
  );
  String get verifyFailed =>
      _t('验证失败：请检查地址、密钥与网络。', 'Verification failed. Check the endpoint, key and network.');
  String get clearConfigTitle => _t('清除 AI 配置？', 'Clear AI configuration?');
  String get clearConfigBody => _t(
    '这会删除本机保存的 API Key、接口地址与模型；已保存的在线开关不变。此操作无法撤销。',
    'This removes the saved API key, endpoint and model from this device. The online switch is unchanged. This cannot be undone.',
  );
  String get clearAction => _t('清除', 'Clear');
  String get emptyNoConfig =>
      _t('尚未配置在线模型', 'No online model configured');
  String get emptyNoConfigBody => _t(
    '填写 OpenAI 兼容接口的 Base URL、API Key 与模型后，才可使用在线生成与在线对话；本地规则提案无需配置，始终可用。',
    'Add the Base URL, API key and model of an OpenAI-compatible endpoint to use online generation and chat; local rule proposals always work without setup.',
  );
  String get editorTitle => _t('编辑配置', 'Edit configuration');
  String get newConfigTitle => _t('填写配置', 'Add configuration');
  String get editorNote => _t(
    '密钥只保存在本机系统安全存储中，不会写入业务数据或日志；验证与在线请求会把它作为鉴权头发送到你填写的接口地址。',
    'The key stays in this device’s secure storage and is never written to business data or logs; verification and online requests send it as an Authorization header to the endpoint you enter.',
  );
  String get keepKeyHint => _t(
    '接口地址不变时留空可保留已保存的密钥；更换地址必须重新填写密钥。',
    'Leave blank to keep the saved key only while the endpoint is unchanged; changing the endpoint requires a new key.',
  );

  /// Loading and error states.
  String get loading => _t('正在读取本机配置…', 'Reading saved configuration…');
  String get loadFailed =>
      _t('无法读取本机安全存储中的 AI 配置。', 'Could not read the AI configuration from secure storage.');
  String get loadRetry => _t('重试读取', 'Retry');
  String get saveFailed =>
      _t('保存失败，本机配置未改动。', 'Could not save. Your saved configuration was not changed.');
  String get clearFailed =>
      _t('清除失败，请重试。', 'Could not clear the configuration. Try again.');
  String get invalidBaseUrl =>
      _t('Base URL 需要是完整的 http(s) 地址。', 'Base URL must be a complete http(s) address.');
  String get apiKeyRequired =>
      _t('请填写 API Key。', 'Enter an API key.');
  String get apiKeyRequiredForNewBase => _t(
    '接口地址已变更，请填写新网关的 API Key；旧密钥不会发送到新地址。',
    'The endpoint changed. Enter an API key for the new gateway; the saved key is never sent there.',
  );
}
