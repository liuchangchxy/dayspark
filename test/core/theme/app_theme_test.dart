import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dayspark/core/theme/app_colors.dart';
import 'package:dayspark/core/theme/app_theme.dart';
import 'package:dayspark/core/theme/app_typography.dart';
import 'package:dayspark/domain/providers/theme_provider.dart';

void main() {
  group('AppTheme', () {
    test('light theme is a valid ThemeData with light brightness', () {
      final theme = AppTheme.light();
      expect(theme, isA<ThemeData>());
      expect(theme.brightness, Brightness.light);
    });

    test('dark theme is a valid ThemeData with dark brightness', () {
      final theme = AppTheme.dark();
      expect(theme, isA<ThemeData>());
      expect(theme.brightness, Brightness.dark);
    });

    test('light theme body font size matches the body token', () {
      expect(
        AppTheme.light().textTheme.bodyLarge?.fontSize,
        AppTypography.body.fontSize,
      );
    });

    test('light theme headline font size is 20', () {
      expect(AppTheme.light().textTheme.headlineSmall?.fontSize, 20);
    });

    test('display-to-body ratio stays at or above 1.7x', () {
      final ratio =
          AppTypography.display.fontSize! / AppTypography.body.fontSize!;
      expect(ratio, greaterThanOrEqualTo(1.7));
    });

    test('card border radius matches compact D Final surfaces', () {
      final theme = AppTheme.light();
      final shape = theme.cardTheme.shape as RoundedRectangleBorder?;
      final borderRadius = shape?.borderRadius as BorderRadius?;
      expect(borderRadius?.topLeft.x, 10);
    });

    test('accent override replaces only the accent pair', () {
      final theme = AppTheme.light(accent: AppColors.lightSuccess);
      expect(theme.colorScheme.primary, AppColors.lightSuccess);
      // Semantic tokens stay on the palette rather than being derived.
      expect(theme.colorScheme.error, AppColors.lightError);
      expect(theme.colorScheme.surface, AppColors.lightSurface);
    });

    test('semantic extension is present on both themes', () {
      expect(AppTheme.light().extension<AppSemanticColors>(), isNotNull);
      expect(AppTheme.dark().extension<AppSemanticColors>(), isNotNull);
    });

    test('toast uses surface and ink in both modes, never inverted', () {
      final light = AppTheme.light().snackBarTheme;
      expect(light.backgroundColor, AppColors.lightSurface);
      expect(
        light.contentTextStyle?.color,
        AppColors.lightTextPrimary,
      );
      final lightShape = light.shape as RoundedRectangleBorder;
      expect(
        lightShape.side.color,
        AppColors.lightSeparator,
      );
      expect(light.actionTextColor, AppColors.lightAccent);

      final dark = AppTheme.dark().snackBarTheme;
      expect(dark.backgroundColor, AppColors.darkSurface);
      expect(dark.contentTextStyle?.color, AppColors.darkTextPrimary);
      expect(
        (dark.shape as RoundedRectangleBorder).side.color,
        AppColors.darkSeparator,
      );
      expect(dark.actionTextColor, AppColors.darkAccent);
    });

    test('theme styles change the whole palette, not only the accent', () {
      expect(AppThemeStyle.values.length, greaterThanOrEqualTo(4));
      for (final style in AppThemeStyle.values) {
        final light = style.palette(Brightness.light);
        final dark = style.palette(Brightness.dark);
        expect(light.brightness, Brightness.light);
        expect(dark.brightness, Brightness.dark);
        // Dark surfaces stay darker than their text in every style.
        expect(dark.bg.computeLuminance(), lessThan(dark.ink.computeLuminance()));
        expect(light.bg.computeLuminance(), greaterThan(light.ink.computeLuminance()));
      }
      final mist = AppThemeStyle.mist.palette(Brightness.light);
      expect(mist.bg, isNot(DsColors.light.bg));
      expect(mist.ink, isNot(DsColors.light.ink));
      expect(mist.line, isNot(DsColors.light.line));
      final sageDark = AppThemeStyle.sage.palette(Brightness.dark);
      expect(sageDark.surface, isNot(DsColors.dark.surface));
      expect(sageDark.ink, isNot(DsColors.dark.ink));

      final themed = AppTheme.light(
        palette: mist,
        accent: AppAccent.blue.light,
      );
      expect(themed.colorScheme.surface, mist.surface);
      expect(themed.colorScheme.primary, AppAccent.blue.light);
      expect(themed.colorScheme.error, mist.danger);
      expect(themed.scaffoldBackgroundColor, mist.bg);
    });
  });
}
