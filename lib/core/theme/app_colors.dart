import 'package:flutter/material.dart';

/// Direction C · Time-first palette: warm paper, near-black ink, one rust accent.
///
/// Two independent palettes — dark is not a tint of light. Do not use raw
/// Color values elsewhere; import from here or read `context.ds`.
@immutable
abstract final class AppColors {
  // ---- light ----
  static const Color lightBackground = Color(0xFFFCFCFA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceSecondary = Color(0xFFF7F7F2);
  static const Color lightSurfaceTertiary = Color(0xFFF0EFE9);
  static const Color lightFree = Color(0xFFF5F4EE);
  static const Color lightTextPrimary = Color(0xFF191A17);
  static const Color lightTextSecondary = Color(0xFF3F413A);
  // Secondary and tertiary text carry real copy, so all three clear WCAG AA on
  // every surface they land on. R9.1 measured the tertiary tier against the
  // secondary surface, not only the page: #6A6D64 measured 4.19:1 on the
  // tertiary surface and was lifted to the prototype's own #5E6158, which the
  // composer and the form rows print their labels in.
  static const Color lightTextTertiary = Color(0xFF5E6158);
  // Faint is for placeholders and disabled marks rather than body copy, so it
  // holds the 3:1 non-text threshold instead of the 4.5:1 one.
  static const Color lightTextFaint = Color(0xFF85887D);
  static const Color lightSeparator = Color(0xFFE8E7E1);
  static const Color lightSeparatorSoft = Color(0xFFF0EFE9);
  static const Color lightAccent = Color(0xFFC2410C);
  static const Color lightAccentHover = Color(0xFF9A330A);
  static const Color lightAccentSoft = Color(0xFFFBEEE7);
  static const Color lightAccentTint = Color(0xFFFDF4EF);
  static const Color lightWarm = Color(0xFF8A7B5F);
  static const Color lightWarmSoft = Color(0xFFF8F5EE);
  static const Color lightSuccess = Color(0xFF5E7A64);
  static const Color lightSuccessSoft = Color(0xFFF1F5F1);
  static const Color lightWarning = Color(0xFF7D5416);
  static const Color lightWarningSoft = Color(0xFFF4ECDD);
  static const Color lightError = Color(0xFFA8481E);
  static const Color lightErrorSoft = Color(0xFFFBF1EB);
  static const Color lightNavBg = Color(0xFFFCFCFA);
  static const Color lightNavActive = Color(0xFFFBEEE7);
  static const Color lightScrim = Color(0x66191A17);
  static const Color lightWork = Color(0xFF5F7183);
  static const Color lightWorkBg = Color(0xFFF3F5F6);
  static const Color lightDoneInk = Color(0xFFA5A79D);
  static const Color lightDoneBg = Color(0xFFF7F7F2);
  static const Color lightDoneLine = Color(0xFFDEDDD5);

  // ---- dark ----
  static const Color darkBackground = Color(0xFF131311);
  static const Color darkSurface = Color(0xFF1A1B18);
  static const Color darkSurfaceSecondary = Color(0xFF1D1E1A);
  static const Color darkSurfaceTertiary = Color(0xFF232420);
  static const Color darkFree = Color(0xFF20211C);
  static const Color darkTextPrimary = Color(0xFFECECE6);
  static const Color darkTextSecondary = Color(0xFFB9BAB1);
  static const Color darkTextTertiary = Color(0xFF8E9087);
  static const Color darkTextFaint = Color(0xFF6E7069);
  static const Color darkSeparator = Color(0xFF2C2D28);
  static const Color darkSeparatorSoft = Color(0xFF232420);
  static const Color darkAccent = Color(0xFFE0703C);
  static const Color darkAccentHover = Color(0xFFF08A55);
  static const Color darkAccentSoft = Color(0xFF33211A);
  static const Color darkAccentTint = Color(0xFF2A1C15);
  static const Color darkWarm = Color(0xFFBFAE8D);
  static const Color darkWarmSoft = Color(0xFF24211A);
  static const Color darkSuccess = Color(0xFF8FAE96);
  static const Color darkSuccessSoft = Color(0xFF1B221C);
  static const Color darkWarning = Color(0xFFD6AD6A);
  static const Color darkWarningSoft = Color(0xFF322817);
  static const Color darkError = Color(0xFFD97B52);
  static const Color darkErrorSoft = Color(0xFF33201A);
  static const Color darkNavBg = Color(0xFF131311);
  static const Color darkNavActive = Color(0xFF33211A);
  static const Color darkScrim = Color(0xB3000000);
  static const Color darkWork = Color(0xFF8FA2B5);
  static const Color darkWorkBg = Color(0xFF1C2024);
  static const Color darkDoneInk = Color(0xFF6E7069);
  static const Color darkDoneBg = Color(0xFF1D1E1A);
  static const Color darkDoneLine = Color(0xFF34352F);

  static const Color lightBorder = lightSeparator;
  static const Color darkBorder = darkSeparator;
}

/// The full Direction C token set as a ThemeExtension, so both new UI and any
/// leftover call sites read the same palette.
@immutable
class DsColors extends ThemeExtension<DsColors> {
  const DsColors({
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.free,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.faint,
    required this.line,
    required this.lineSoft,
    required this.primary,
    required this.primaryHover,
    required this.primarySoft,
    required this.primaryTint,
    required this.onPrimary,
    required this.warm,
    required this.warmSoft,
    required this.warn,
    required this.warnSoft,
    required this.danger,
    required this.dangerSoft,
    required this.success,
    required this.successSoft,
    required this.work,
    required this.workBg,
    required this.doneInk,
    required this.doneBg,
    required this.doneLine,
    required this.navBg,
    required this.navActive,
    required this.scrim,
    this.shadow = const Color(0x12191A17),
    this.shadowStrong = const Color(0x38191A17),
    this.radiusScale = 1.0,
  });

  final Brightness brightness;
  final Color bg;
  final Color surface;
  final Color surface2;
  final Color surface3;
  final Color free;
  final Color ink;
  final Color ink2;
  final Color ink3;
  final Color faint;
  final Color line;
  final Color lineSoft;
  final Color primary;
  final Color primaryHover;
  final Color primarySoft;
  final Color primaryTint;
  final Color onPrimary;
  final Color warm;
  final Color warmSoft;
  final Color warn;
  final Color warnSoft;
  final Color danger;
  final Color dangerSoft;
  final Color success;
  final Color successSoft;
  final Color work;
  final Color workBg;
  final Color doneInk;
  final Color doneBg;
  final Color doneLine;
  final Color navBg;
  final Color navActive;
  final Color scrim;

  /// Colour of the small (1px-like) elevation shadow used by raised chips and
  /// rows. Each theme style tints its own shadows instead of sharing warm ink.
  final Color shadow;

  /// Colour of the large floating shadow used by sheets, the composer and the
  /// desktop search panel.
  final Color shadowStrong;

  /// Multiplier applied to the shared corner radii so each style has its own
  /// shape character (crisp for mist, rounder for plum). 1.0 is the baseline.
  final double radiusScale;

  /// Scales a base corner radius (an `R9Size.rN` token) by this style's
  /// [radiusScale].
  double r(double base) => base * radiusScale;

  bool get isDark => brightness == Brightness.dark;

  static const DsColors light = DsColors(
    brightness: Brightness.light,
    bg: AppColors.lightBackground,
    surface: AppColors.lightSurface,
    surface2: AppColors.lightSurfaceSecondary,
    surface3: AppColors.lightSurfaceTertiary,
    free: AppColors.lightFree,
    ink: AppColors.lightTextPrimary,
    ink2: AppColors.lightTextSecondary,
    ink3: AppColors.lightTextTertiary,
    faint: AppColors.lightTextFaint,
    line: AppColors.lightSeparator,
    lineSoft: AppColors.lightSeparatorSoft,
    primary: AppColors.lightAccent,
    primaryHover: AppColors.lightAccentHover,
    primarySoft: AppColors.lightAccentSoft,
    primaryTint: AppColors.lightAccentTint,
    onPrimary: Colors.white,
    warm: AppColors.lightWarm,
    warmSoft: AppColors.lightWarmSoft,
    warn: AppColors.lightWarning,
    warnSoft: AppColors.lightWarningSoft,
    danger: AppColors.lightError,
    dangerSoft: AppColors.lightErrorSoft,
    success: AppColors.lightSuccess,
    successSoft: AppColors.lightSuccessSoft,
    work: AppColors.lightWork,
    workBg: AppColors.lightWorkBg,
    doneInk: AppColors.lightDoneInk,
    doneBg: AppColors.lightDoneBg,
    doneLine: AppColors.lightDoneLine,
    navBg: AppColors.lightNavBg,
    navActive: AppColors.lightNavActive,
    scrim: AppColors.lightScrim,
  );

  static const DsColors dark = DsColors(
    brightness: Brightness.dark,
    bg: AppColors.darkBackground,
    surface: AppColors.darkSurface,
    surface2: AppColors.darkSurfaceSecondary,
    surface3: AppColors.darkSurfaceTertiary,
    free: AppColors.darkFree,
    ink: AppColors.darkTextPrimary,
    ink2: AppColors.darkTextSecondary,
    ink3: AppColors.darkTextTertiary,
    faint: AppColors.darkTextFaint,
    line: AppColors.darkSeparator,
    lineSoft: AppColors.darkSeparatorSoft,
    primary: AppColors.darkAccent,
    primaryHover: AppColors.darkAccentHover,
    primarySoft: AppColors.darkAccentSoft,
    primaryTint: AppColors.darkAccentTint,
    onPrimary: Colors.white,
    warm: AppColors.darkWarm,
    warmSoft: AppColors.darkWarmSoft,
    warn: AppColors.darkWarning,
    warnSoft: AppColors.darkWarningSoft,
    danger: AppColors.darkError,
    dangerSoft: AppColors.darkErrorSoft,
    success: AppColors.darkSuccess,
    successSoft: AppColors.darkSuccessSoft,
    work: AppColors.darkWork,
    workBg: AppColors.darkWorkBg,
    doneInk: AppColors.darkDoneInk,
    doneBg: AppColors.darkDoneBg,
    doneLine: AppColors.darkDoneLine,
    navBg: AppColors.darkNavBg,
    navActive: AppColors.darkNavActive,
    scrim: AppColors.darkScrim,
  );

  @override
  DsColors copyWith({
    Brightness? brightness,
    Color? bg,
    Color? surface,
    Color? surface2,
    Color? surface3,
    Color? free,
    Color? ink,
    Color? ink2,
    Color? ink3,
    Color? faint,
    Color? line,
    Color? lineSoft,
    Color? primary,
    Color? primaryHover,
    Color? primarySoft,
    Color? primaryTint,
    Color? onPrimary,
    Color? warm,
    Color? warmSoft,
    Color? warn,
    Color? warnSoft,
    Color? danger,
    Color? dangerSoft,
    Color? success,
    Color? successSoft,
    Color? work,
    Color? workBg,
    Color? doneInk,
    Color? doneBg,
    Color? doneLine,
    Color? navBg,
    Color? navActive,
    Color? scrim,
    Color? shadow,
    Color? shadowStrong,
    double? radiusScale,
  }) {
    return DsColors(
      brightness: brightness ?? this.brightness,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      free: free ?? this.free,
      ink: ink ?? this.ink,
      ink2: ink2 ?? this.ink2,
      ink3: ink3 ?? this.ink3,
      faint: faint ?? this.faint,
      line: line ?? this.line,
      lineSoft: lineSoft ?? this.lineSoft,
      primary: primary ?? this.primary,
      primaryHover: primaryHover ?? this.primaryHover,
      primarySoft: primarySoft ?? this.primarySoft,
      primaryTint: primaryTint ?? this.primaryTint,
      onPrimary: onPrimary ?? this.onPrimary,
      warm: warm ?? this.warm,
      warmSoft: warmSoft ?? this.warmSoft,
      warn: warn ?? this.warn,
      warnSoft: warnSoft ?? this.warnSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      success: success ?? this.success,
      successSoft: successSoft ?? this.successSoft,
      work: work ?? this.work,
      workBg: workBg ?? this.workBg,
      doneInk: doneInk ?? this.doneInk,
      doneBg: doneBg ?? this.doneBg,
      doneLine: doneLine ?? this.doneLine,
      navBg: navBg ?? this.navBg,
      navActive: navActive ?? this.navActive,
      scrim: scrim ?? this.scrim,
      shadow: shadow ?? this.shadow,
      shadowStrong: shadowStrong ?? this.shadowStrong,
      radiusScale: radiusScale ?? this.radiusScale,
    );
  }

  /// Preset accents swap only the accent pair; the rest stays paper + ink.
  DsColors withAccent(Color accent) => copyWith(
    primary: accent,
    primaryHover: Color.lerp(
      accent,
      isDark ? Colors.white : Colors.black,
      0.14,
    )!,
    primarySoft: Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.22 : 0.10),
      surface,
    ),
    primaryTint: Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.14 : 0.06),
      surface,
    ),
    onPrimary: accent.computeLuminance() > 0.5
        ? const Color(0xFF14140F)
        : Colors.white,
    navActive: Color.alphaBlend(
      accent.withValues(alpha: isDark ? 0.22 : 0.10),
      navBg,
    ),
  );

  @override
  DsColors lerp(DsColors? other, double t) {
    if (other == null) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return DsColors(
      brightness: t < 0.5 ? brightness : other.brightness,
      bg: l(bg, other.bg),
      surface: l(surface, other.surface),
      surface2: l(surface2, other.surface2),
      surface3: l(surface3, other.surface3),
      free: l(free, other.free),
      ink: l(ink, other.ink),
      ink2: l(ink2, other.ink2),
      ink3: l(ink3, other.ink3),
      faint: l(faint, other.faint),
      line: l(line, other.line),
      lineSoft: l(lineSoft, other.lineSoft),
      primary: l(primary, other.primary),
      primaryHover: l(primaryHover, other.primaryHover),
      primarySoft: l(primarySoft, other.primarySoft),
      primaryTint: l(primaryTint, other.primaryTint),
      onPrimary: l(onPrimary, other.onPrimary),
      warm: l(warm, other.warm),
      warmSoft: l(warmSoft, other.warmSoft),
      warn: l(warn, other.warn),
      warnSoft: l(warnSoft, other.warnSoft),
      danger: l(danger, other.danger),
      dangerSoft: l(dangerSoft, other.dangerSoft),
      success: l(success, other.success),
      successSoft: l(successSoft, other.successSoft),
      work: l(work, other.work),
      workBg: l(workBg, other.workBg),
      doneInk: l(doneInk, other.doneInk),
      doneBg: l(doneBg, other.doneBg),
      doneLine: l(doneLine, other.doneLine),
      navBg: l(navBg, other.navBg),
      navActive: l(navActive, other.navActive),
      scrim: l(scrim, other.scrim),
      shadow: l(shadow, other.shadow),
      shadowStrong: l(shadowStrong, other.shadowStrong),
      radiusScale: radiusScale + (other.radiusScale - radiusScale) * t,
    );
  }

  // ── Theme style palettes ────────────────────────────────────────────────
  // Each style is a complete light/dark token set. Accent still overlays the
  // primary family independently, so a style changes the whole paper/ink
  // temperature rather than only one hue.

  // Each style's primary matches its suggested accent (blue / green / purple),
  // so picking a style visibly changes the accent family too.
  static final DsColors mistLight = DsColors.light
      .copyWith(
        bg: const Color(0xFFF6F8FA),
        surface: const Color(0xFFFFFFFF),
        surface2: const Color(0xFFF0F3F6),
        surface3: const Color(0xFFE7ECF1),
        free: const Color(0xFFEEF2F6),
        ink: const Color(0xFF17202A),
        ink2: const Color(0xFF33414E),
        ink3: const Color(0xFF526170),
        faint: const Color(0xFF7A8896),
        line: const Color(0xFFDDE4EB),
        lineSoft: const Color(0xFFE8EDF2),
        warm: const Color(0xFF6B7F95),
        warmSoft: const Color(0xFFEDF2F7),
        success: const Color(0xFF4C7A63),
        successSoft: const Color(0xFFEEF5F1),
        warn: const Color(0xFF8A6522),
        warnSoft: const Color(0xFFF5EFE1),
        danger: const Color(0xFFB0473A),
        dangerSoft: const Color(0xFFFBEEEC),
        work: const Color(0xFF4F6D8A),
        workBg: const Color(0xFFEEF3F8),
        doneInk: const Color(0xFF96A2AE),
        doneBg: const Color(0xFFF0F3F6),
        doneLine: const Color(0xFFD5DEE7),
        navBg: const Color(0xFFF6F8FA),
        scrim: const Color(0x6617202A),
        shadow: const Color(0x14202A38),
        shadowStrong: const Color(0x40202A38),
        radiusScale: 0.85,
      )
      .withAccent(const Color(0xFF2D4F7C));

  static final DsColors mistDark = DsColors.dark
      .copyWith(
        bg: const Color(0xFF0F141A),
        surface: const Color(0xFF161D25),
        surface2: const Color(0xFF1B2430),
        surface3: const Color(0xFF222D3A),
        free: const Color(0xFF1C2632),
        ink: const Color(0xFFE8EEF4),
        ink2: const Color(0xFFB6C3D0),
        ink3: const Color(0xFF8A99A9),
        faint: const Color(0xFF667585),
        line: const Color(0xFF2A3644),
        lineSoft: const Color(0xFF212C38),
        warm: const Color(0xFFA8B9CC),
        warmSoft: const Color(0xFF1D2733),
        success: const Color(0xFF86B59D),
        successSoft: const Color(0xFF17251F),
        warn: const Color(0xFFD8B06A),
        warnSoft: const Color(0xFF2C2518),
        danger: const Color(0xFFE08A7A),
        dangerSoft: const Color(0xFF321E1B),
        work: const Color(0xFF91AECB),
        workBg: const Color(0xFF1A2430),
        doneInk: const Color(0xFF667585),
        doneBg: const Color(0xFF1B2430),
        doneLine: const Color(0xFF334252),
        navBg: const Color(0xFF0F141A),
        scrim: const Color(0xB3000000),
        shadow: const Color(0x1A000000),
        shadowStrong: const Color(0xA6000000),
        radiusScale: 0.85,
      )
      .withAccent(const Color(0xFF8FB0D9));

  static final DsColors sageLight = DsColors.light
      .copyWith(
        bg: const Color(0xFFF7F9F4),
        surface: const Color(0xFFFFFFFF),
        surface2: const Color(0xFFF1F5EC),
        surface3: const Color(0xFFE8EEE1),
        free: const Color(0xFFEFF3E9),
        ink: const Color(0xFF1C221A),
        ink2: const Color(0xFF3D483A),
        ink3: const Color(0xFF586455),
        faint: const Color(0xFF7F8B7C),
        line: const Color(0xFFDDE5D6),
        lineSoft: const Color(0xFFE9EFE4),
        warm: const Color(0xFF7B8A65),
        warmSoft: const Color(0xFFF1F4EA),
        success: const Color(0xFF52775B),
        successSoft: const Color(0xFFEEF5EF),
        warn: const Color(0xFF806322),
        warnSoft: const Color(0xFFF5EFE0),
        danger: const Color(0xFFA54C2E),
        dangerSoft: const Color(0xFFFBEFE9),
        work: const Color(0xFF5F7A73),
        workBg: const Color(0xFFEFF4F2),
        doneInk: const Color(0xFF9AA596),
        doneBg: const Color(0xFFF1F5EC),
        doneLine: const Color(0xFFD8E0D0),
        navBg: const Color(0xFFF7F9F4),
        scrim: const Color(0x661A2117),
        shadow: const Color(0x141A2117),
        shadowStrong: const Color(0x381A2117),
        radiusScale: 1.05,
      )
      .withAccent(const Color(0xFF4C6B55));

  static final DsColors sageDark = DsColors.dark
      .copyWith(
        bg: const Color(0xFF10150F),
        surface: const Color(0xFF171E15),
        surface2: const Color(0xFF1C2419),
        surface3: const Color(0xFF232D20),
        free: const Color(0xFF1E271B),
        ink: const Color(0xFFE9EFE4),
        ink2: const Color(0xFFB9C6B0),
        ink3: const Color(0xFF8E9D84),
        faint: const Color(0xFF697760),
        line: const Color(0xFF2C3827),
        lineSoft: const Color(0xFF232D1F),
        warm: const Color(0xFFB6C3A0),
        warmSoft: const Color(0xFF222B1C),
        success: const Color(0xFF8FB596),
        successSoft: const Color(0xFF18231A),
        warn: const Color(0xFFD1AD6B),
        warnSoft: const Color(0xFF2D2617),
        danger: const Color(0xFFDB8A6B),
        dangerSoft: const Color(0xFF311F18),
        work: const Color(0xFF93ADA2),
        workBg: const Color(0xFF1A2420),
        doneInk: const Color(0xFF697760),
        doneBg: const Color(0xFF1C2419),
        doneLine: const Color(0xFF35432F),
        navBg: const Color(0xFF10150F),
        scrim: const Color(0xB3000000),
        shadow: const Color(0x121A2117),
        shadowStrong: const Color(0x9E000000),
        radiusScale: 1.05,
      )
      .withAccent(const Color(0xFFA3C4A8));

  static final DsColors plumLight = DsColors.light
      .copyWith(
        bg: const Color(0xFFFAF6F8),
        surface: const Color(0xFFFFFFFF),
        surface2: const Color(0xFFF5EEF2),
        surface3: const Color(0xFFECE2E9),
        free: const Color(0xFFF3ECF0),
        ink: const Color(0xFF1F1A1E),
        ink2: const Color(0xFF463B43),
        ink3: const Color(0xFF62525E),
        faint: const Color(0xFF8B7C88),
        line: const Color(0xFFE6D9E1),
        lineSoft: const Color(0xFFF0E7EC),
        warm: const Color(0xFF8B7284),
        warmSoft: const Color(0xFFF5EEF3),
        success: const Color(0xFF5E7765),
        successSoft: const Color(0xFFF0F5F1),
        warn: const Color(0xFF806022),
        warnSoft: const Color(0xFFF5EEE0),
        danger: const Color(0xFFA8452F),
        dangerSoft: const Color(0xFFFBEEEB),
        work: const Color(0xFF6F6A8C),
        workBg: const Color(0xFFF1F0F6),
        doneInk: const Color(0xFFA69AA3),
        doneBg: const Color(0xFFF5EEF2),
        doneLine: const Color(0xFFE0D1DB),
        navBg: const Color(0xFFFAF6F8),
        scrim: const Color(0x661F1720),
        shadow: const Color(0x141F1720),
        shadowStrong: const Color(0x381F1720),
        radiusScale: 1.15,
      )
      .withAccent(const Color(0xFF63556F));

  static final DsColors plumDark = DsColors.dark
      .copyWith(
        bg: const Color(0xFF151114),
        surface: const Color(0xFF1E181D),
        surface2: const Color(0xFF241C22),
        surface3: const Color(0xFF2D232A),
        free: const Color(0xFF271E25),
        ink: const Color(0xFFF0E8EE),
        ink2: const Color(0xFFC7B9C3),
        ink3: const Color(0xFF9B8A96),
        faint: const Color(0xFF746571),
        line: const Color(0xFF392D35),
        lineSoft: const Color(0xFF2C2229),
        warm: const Color(0xFFC0A8B7),
        warmSoft: const Color(0xFF2A2027),
        success: const Color(0xFF8FB096),
        successSoft: const Color(0xFF1B241D),
        warn: const Color(0xFFD4AD6C),
        warnSoft: const Color(0xFF2E2517),
        danger: const Color(0xFFDE8770),
        dangerSoft: const Color(0xFF31201B),
        work: const Color(0xFFA8A1C8),
        workBg: const Color(0xFF221F2B),
        doneInk: const Color(0xFF746571),
        doneBg: const Color(0xFF241C22),
        doneLine: const Color(0xFF42333D),
        navBg: const Color(0xFF151114),
        scrim: const Color(0xB3000000),
        shadow: const Color(0x121F1720),
        shadowStrong: const Color(0x9E000000),
        radiusScale: 1.15,
      )
      .withAccent(const Color(0xFFB7A5C6));
}
