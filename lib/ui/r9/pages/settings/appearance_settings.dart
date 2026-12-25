import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/providers/theme_provider.dart';
import '../../primitives.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Settings · 外观. Theme mode, theme style, accent and text size. Interface
/// language, start page and navigation order live in Settings · 通用.
class R9AppearanceSettings extends ConsumerWidget {
  const R9AppearanceSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.r9s;
    final themeMode = ref.watch(themeModeProvider);
    final style = ref.watch(themeStyleProvider);
    final accent = ref.watch(themeColorProvider);
    final textScale = ref.watch(textScaleOptionProvider);
    final brightness = Theme.of(context).brightness;
    final localizationsLocale = Localizations.localeOf(context);

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.sectionAppearance, intro: s.appearanceIntro),
        R9SectionHead(label: s.themeSection),
        // settings.js appearance(): each preference is a `.quick` row of pill
        // buttons under its own section head — not a card of labelled fields.
        R9QuickRow<ThemeMode>(
          value: themeMode,
          onChanged: (mode) =>
              ref.read(themeModeProvider.notifier).setThemeMode(mode),
          options: [
            (ThemeMode.system, s.themeSystem),
            (ThemeMode.light, s.themeLight),
            (ThemeMode.dark, s.themeDark),
          ],
        ),
        R9SectionHead(label: s.styleSection),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final option in AppThemeStyle.values)
              _StyleChoice(
                label: s.styleName(option.zhName, option.enName),
                palette: option.palette(brightness),
                selected: option == style,
                onTap: () =>
                    ref.read(themeStyleProvider.notifier).setStyle(option),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _ThemePreview(
          palette: style
              .palette(brightness)
              .withAccent(accent.resolve(brightness)),
          styleLabel: s.styleName(style.zhName, style.enName),
          accentLabel: s.accentName(accent.zhName, accent.enName),
          sampleTitle: s.themePreviewTitle,
          sampleBody: s.themePreviewBody,
          sampleAction: s.themePreviewAction,
        ),
        const SizedBox(height: 12),
        R9SectionHead(label: s.accentSection),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final option in AppAccent.values)
              _AccentChoice(
                label: s.accentName(option.zhName, option.enName),
                color: option.resolve(brightness),
                selected: option == accent,
                onTap: () =>
                    ref.read(themeColorProvider.notifier).setAccent(option),
              ),
          ],
        ),
        R9SectionHead(label: s.fontSizeSection),
        R9QuickRow<TextScaleOption>(
          value: textScale,
          onChanged: (option) =>
              ref.read(textScaleOptionProvider.notifier).setOption(option),
          options: [
            for (final option in TextScaleOption.values)
              (option, option.nameFor(localizationsLocale)),
          ],
        ),
        R9SettingsNote(s.fontSizeNote),
      ],
    );
  }
}

/// A theme-style chip: a miniature surface/paper swatch plus its accent dot,
/// so the choice reads as a palette rather than a single colour.
class _StyleChoice extends StatelessWidget {
  const _StyleChoice({
    required this.label,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final DsColors palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Material(
      color: selected ? ds.surface : Colors.transparent,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        child: Container(
          height: context.r9Desktop ? 34 : 48,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: selected ? ds.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
            border: Border.all(color: selected ? ds.ink : ds.line),
            boxShadow: selected
                ? [BoxShadow(color: ds.ink, spreadRadius: 1)]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 22,
                height: 18,
                padding: const EdgeInsets.all(2.5),
                decoration: BoxDecoration(
                  color: palette.bg,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: palette.line),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 6,
                      height: 13,
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(1.5),
                        border: Border.all(color: palette.lineSoft),
                      ),
                    ),
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: palette.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: R9Type.micro.copyWith(
                  fontSize: 11.5,
                  color: selected ? ds.ink : ds.ink2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccentChoice extends StatelessWidget {
  const _AccentChoice({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Tooltip(
      message: label,
      child: Material(
        color: selected ? ds.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
          child: Container(
            // `.ac-grid button` is 34px on desktop; the ≤999px rule raises it
            // to a 48px-tall cell on phones.
            height: context.r9Desktop ? 34 : 48,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              // The ring is a shadow behind the chip, so the box needs its own
              // fill; without it the shadow shows through the whole cell.
              color: selected ? ds.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
              border: Border.all(color: selected ? ds.ink : ds.line),
              // `.ac-grid button.on` adds `box-shadow: 0 0 0 1px var(--ink)`
              // on top of the border, so the chosen chip reads as a 2px ring.
              boxShadow: selected
                  ? [BoxShadow(color: ds.ink, spreadRadius: 1)]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                R9Dot(color: color, size: 14),
                if (!context.r9Desktop) ...[
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: R9Type.micro.copyWith(
                      fontSize: 11.5,
                      color: selected ? ds.ink : ds.ink2,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A live miniature of the current style + accent combination: page paper,
/// raised card, primary text, secondary text, a primary button and a danger
/// dot. It reads the same `DsColors` the app uses, so it is a real preview of
/// the chosen theme rather than a static illustration.
class _ThemePreview extends StatelessWidget {
  const _ThemePreview({
    required this.palette,
    required this.styleLabel,
    required this.accentLabel,
    required this.sampleTitle,
    required this.sampleBody,
    required this.sampleAction,
  });

  final DsColors palette;
  final String styleLabel;
  final String accentLabel;
  final String sampleTitle;
  final String sampleBody;
  final String sampleAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.bg,
        borderRadius: BorderRadius.circular(palette.r(R9Size.r6)),
        border: Border.all(color: palette.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(palette.r(R9Size.r4)),
                  border: Border.all(color: palette.lineSoft),
                ),
                child: Text(
                  sampleTitle,
                  style: R9Type.rowTitle.copyWith(color: palette.ink),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$styleLabel · $accentLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.micro.copyWith(color: palette.ink3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            sampleBody,
            style: R9Type.body.copyWith(fontSize: 12, color: palette.ink2),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: palette.primary,
                  borderRadius: BorderRadius.circular(palette.r(R9Size.r4)),
                ),
                child: Text(
                  sampleAction,
                  style: R9Type.micro.copyWith(
                    color: palette.onPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: palette.primarySoft,
                  borderRadius: BorderRadius.circular(palette.r(R9Size.r4)),
                ),
                child: Text(
                  sampleAction,
                  style: R9Type.micro.copyWith(color: palette.primary),
                ),
              ),
              const Spacer(),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: palette.success,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: palette.warn,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: palette.danger,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
