import 'package:dayspark/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const themeModePrefKey = 'theme_mode';
const _keyThemeColor = 'theme_color';
const _keyThemeStyle = 'theme_style';
const textScalePrefKey = 'text_scale';

/// The accent saved by the settings page, for painters with no widget tree to
/// read `themeColorProvider` from — the home-widget snapshot is the one caller.
AppAccent readStoredAccent(SharedPreferences prefs) {
  final raw = prefs.get(_keyThemeColor);
  if (raw is String) return AppAccent.fromId(raw);
  if (raw is int) return AppAccent.fromLegacyColor(raw);
  return AppAccent.terracotta;
}

/// The locked accent presets (DESIGN 主题色条款).
///
/// Each preset carries a matched light/dark pair. Users pick a preset, never a
/// raw color — a free picker lets one bad hue drag the whole surface family
/// off the token table. [terracotta] is the app's own accent, so it is first
/// and it is what an install with no stored choice gets.
enum AppAccent {
  terracotta(
    'terracotta',
    '陶土',
    'Terracotta',
    Color(0xFFC2410C),
    Color(0xFFE0703C),
  ),
  blue('blue', '蓝', 'Blue', Color(0xFF2D4F7C), Color(0xFF8FB0D9)),
  teal('teal', '青', 'Teal', Color(0xFF3F6B68), Color(0xFF8FB8B2)),
  green('green', '绿', 'Green', Color(0xFF4C6B55), Color(0xFFA3C4A8)),
  orange('orange', '橙', 'Orange', Color(0xFF8A5237), Color(0xFFD9A184)),
  purple('purple', '紫', 'Purple', Color(0xFF63556F), Color(0xFFB7A5C6)),
  pink('pink', '玫红', 'Rose', Color(0xFF85525F), Color(0xFFC99AA5));

  const AppAccent(this.id, this.zhName, this.enName, this.light, this.dark);

  final String id;
  final String zhName;
  final String enName;
  final Color light;
  final Color dark;

  Color resolve(Brightness brightness) =>
      brightness == Brightness.light ? light : dark;

  String nameFor(Locale locale) =>
      locale.languageCode == 'zh' ? zhName : enName;

  static AppAccent fromId(String? id) =>
      values.firstWhere((a) => a.id == id, orElse: () => AppAccent.terracotta);

  /// Maps a color stored by the old free-picker onto the nearest preset.
  static AppAccent fromLegacyColor(int? argb) {
    if (argb == null) return AppAccent.terracotta;
    const legacy = {
      0xFF007AFF: AppAccent.blue,
      0xFF5AC8FA: AppAccent.teal,
      0xFF34C759: AppAccent.green,
      0xFFFF9500: AppAccent.orange,
      0xFFAF52DE: AppAccent.purple,
      0xFFFF2D55: AppAccent.pink,
    };
    final mapped = legacy[argb];
    if (mapped != null) return mapped;
    final color = Color(argb);
    for (final accent in values) {
      if (accent.light == color || accent.dark == color) return accent;
    }
    return AppAccent.terracotta;
  }
}

/// Whole-scheme palettes (DESIGN 主题风格扩展).
///
/// A style changes the paper, surface, ink and semantic families together, in
/// both light and dark mode. It also carries a suggested accent; picking a
/// style applies that accent, after which the accent presets stay independent.
enum AppThemeStyle {
  paper('paper', '暖纸', 'Warm paper', 'terracotta'),
  mist('mist', '雾蓝', 'Mist', 'blue'),
  sage('sage', '松绿', 'Sage', 'green'),
  plum('plum', '暮紫', 'Plum', 'purple');

  const AppThemeStyle(this.id, this.zhName, this.enName, this.accentId);

  final String id;
  final String zhName;
  final String enName;
  final String accentId;

  AppAccent get suggestedAccent => AppAccent.fromId(accentId);

  DsColors palette(Brightness brightness) => switch ((this, brightness)) {
    (AppThemeStyle.paper, Brightness.light) => DsColors.light,
    (AppThemeStyle.paper, Brightness.dark) => DsColors.dark,
    (AppThemeStyle.mist, Brightness.light) => DsColors.mistLight,
    (AppThemeStyle.mist, Brightness.dark) => DsColors.mistDark,
    (AppThemeStyle.sage, Brightness.light) => DsColors.sageLight,
    (AppThemeStyle.sage, Brightness.dark) => DsColors.sageDark,
    (AppThemeStyle.plum, Brightness.light) => DsColors.plumLight,
    (AppThemeStyle.plum, Brightness.dark) => DsColors.plumDark,
  };

  String nameFor(Locale locale) =>
      locale.languageCode == 'zh' ? zhName : enName;

  static AppThemeStyle fromId(String? id) =>
      values.firstWhere((s) => s.id == id, orElse: () => AppThemeStyle.paper);
}

final themeStyleProvider =
    StateNotifierProvider<ThemeStyleNotifier, AppThemeStyle>(
      (ref) => ThemeStyleNotifier(ref),
    );

class ThemeStyleNotifier extends StateNotifier<AppThemeStyle> {
  ThemeStyleNotifier(this._ref) : super(AppThemeStyle.paper) {
    _load();
  }

  final Ref _ref;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_keyThemeStyle);
    if (saved != null && mounted) state = AppThemeStyle.fromId(saved);
  }

  Future<void> setStyle(AppThemeStyle style) async {
    final previous = state;
    state = style;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemeStyle, style.id);
    // Theme style and accent are independent choices. A style only carries its
    // suggested accent while the user has never picked one, or while the
    // accent is still the previous style's suggestion; an accent the user
    // chose themselves survives every style change.
    final savedAccent = prefs.getString(_keyThemeColor);
    final followingSuggestion =
        savedAccent == null || savedAccent == previous.suggestedAccent.id;
    if (followingSuggestion) {
      await _ref
          .read(themeColorProvider.notifier)
          .setAccent(style.suggestedAccent);
    }
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>(
  (ref) => ThemeModeNotifier(),
);

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier() : super(ThemeMode.system) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(themeModePrefKey);
    if (saved != null) {
      state = ThemeMode.values.firstWhere(
        (m) => m.name == saved,
        orElse: () => ThemeMode.system,
      );
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(themeModePrefKey, mode.name);
  }
}

final themeColorProvider = StateNotifierProvider<ThemeColorNotifier, AppAccent>(
  (ref) => ThemeColorNotifier(),
);

class ThemeColorNotifier extends StateNotifier<AppAccent> {
  ThemeColorNotifier() : super(AppAccent.terracotta) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.get(_keyThemeColor);
    if (raw is String) {
      if (mounted) state = AppAccent.fromId(raw);
      return;
    }
    if (raw is int) {
      final migrated = AppAccent.fromLegacyColor(raw);
      if (mounted) state = migrated;
      await prefs.setString(_keyThemeColor, migrated.id);
      return;
    }
    // A saved style without a saved accent (first run after choosing a style
    // elsewhere) falls back to the style's own suggested accent.
    final savedStyle = prefs.getString(_keyThemeStyle);
    if (savedStyle != null) {
      if (mounted) state = AppThemeStyle.fromId(savedStyle).suggestedAccent;
    }
  }

  Future<void> setAccent(AppAccent accent) async {
    state = accent;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyThemeColor, accent.id);
  }
}

/// Global text-size preference. Multiplies the platform text scale inside
/// `MaterialApp.builder`, so every surface (including compact calendar labels)
/// follows one user choice.
enum TextScaleOption {
  standard('standard', '标准', 'Standard', 1.0),
  large('large', '大', 'Large', 1.12),
  xlarge('xlarge', '特大', 'Extra large', 1.25);

  const TextScaleOption(this.id, this.zhName, this.enName, this.factor);

  final String id;
  final String zhName;
  final String enName;
  final double factor;

  String nameFor(Locale locale) =>
      locale.languageCode == 'zh' ? zhName : enName;

  static TextScaleOption fromId(String? id) => values.firstWhere(
    (o) => o.id == id,
    orElse: () => TextScaleOption.standard,
  );
}

final textScaleOptionProvider =
    StateNotifierProvider<TextScaleOptionNotifier, TextScaleOption>(
      (ref) => TextScaleOptionNotifier(),
    );

class TextScaleOptionNotifier extends StateNotifier<TextScaleOption> {
  TextScaleOptionNotifier() : super(TextScaleOption.standard) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(textScalePrefKey);
    if (saved != null && mounted) {
      state = TextScaleOption.fromId(saved);
    }
  }

  Future<void> setOption(TextScaleOption option) async {
    state = option;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(textScalePrefKey, option.id);
  }
}
