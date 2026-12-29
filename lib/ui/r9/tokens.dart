import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// R9.1 design tokens, measured from the frozen HTML prototype's effective CSS.
///
/// The prototype is the specification: hierarchy is role-based (page date 31,
/// detail title 24, section head 16, list title 14.5/15, body 13–13.5, meta
/// 11.5, caption 10.5), not a four-step multiplier. Weights stop at 600.
abstract final class R9Type {
  static const List<String> fallback = [
    'SF Pro Text',
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei',
    'Noto Sans SC',
    'Segoe UI',
  ];

  static const TextStyle pageDate = TextStyle(
    fontSize: 31,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: -0.31,
    fontFamilyFallback: fallback,
  );

  static const TextStyle pageContext = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.45,
    fontFamilyFallback: fallback,
  );

  static const TextStyle headMeta = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.45,
    fontFeatures: [FontFeature.tabularFigures()],
    fontFamilyFallback: fallback,
  );

  static const TextStyle detailTitle = TextStyle(
    fontSize: 25,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle detailTitleMobile = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle sheetTitle = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w600,
    height: 1.35,
    fontFamilyFallback: fallback,
  );

  static const TextStyle sectionTitle = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle groupLabel = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
    height: 1.25,
    letterSpacing: 0.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle rowTitle = TextStyle(
    fontSize: 15.5,
    fontWeight: FontWeight.w500,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle rowTitleMobile = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle blockTitle = TextStyle(
    fontSize: 15,
    fontWeight: FontWeight.w600,
    height: 1.32,
    fontFamilyFallback: fallback,
  );

  static const TextStyle planTitle = TextStyle(
    fontSize: 14.5,
    fontWeight: FontWeight.w600,
    height: 1.35,
    fontFamilyFallback: fallback,
  );

  static const TextStyle meta = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.45,
    fontFamilyFallback: fallback,
  );

  static const TextStyle blockMeta = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle micro = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle gutter = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w400,
    height: 1.3,
    fontFeatures: [FontFeature.tabularFigures()],
    fontFamilyFallback: fallback,
  );

  static const TextStyle body = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.5,
    fontFamilyFallback: fallback,
  );

  static const TextStyle composerInput = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    height: 1.35,
    fontFamilyFallback: fallback,
  );

  static const TextStyle fieldLabel = TextStyle(
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle fieldValue = TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.4,
    fontFeatures: [FontFeature.tabularFigures()],
    fontFamilyFallback: fallback,
  );

  static const TextStyle button = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle buttonStrong = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    height: 1.3,
    fontFamilyFallback: fallback,
  );

  static const TextStyle hint = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.4,
    fontFamilyFallback: fallback,
  );

  static const TextStyle dockLabel = TextStyle(
    fontSize: 12.5,
    fontWeight: FontWeight.w500,
    height: 1.2,
    fontFamilyFallback: fallback,
  );
}

abstract final class R9Size {
  static const double desktopBreakpoint = 1000;
  static const double narrowDesktop = 1180;

  static const double topBarHeight = 54;
  static const double rowMinHeight = 62;
  static const double rowMinHeightMobile = 58;
  static const double checkSize = 19;
  static const double checkHit = 44;

  /// Minimum comfortable tap target for icon buttons, text actions and
  /// compact controls (Material's 48dp guidance).
  static const double touchTarget = 48;
  static const double timeGutter = 62;
  static const double blockRadius = 8;
  static const double composerWidth = 680;
  static const double composerBarHeight = 42;
  static const double dockHeight = 64;

  /// Desktop detail pane width. The default is the frozen prototype's 400px;
  /// the left-edge drag handle lets a person resize within the clamps below.
  static const double detailPaneWidth = 400;
  static const double detailPaneMinWidth = 320;
  static const double detailPaneMaxWidth = 720;

  /// The master surface to the left of the detail pane (Today, To-dos head,
  /// Calendar toolbar) needs this much room to keep its controls on one row
  /// at the desktop breakpoint, so widening the pane never squeezes it.
  static const double detailPaneMasterMinWidth = 840;

  /// A stored width preference is clamped to [detailPaneMinWidth, max] for
  /// the given [windowWidth]; [max] itself never exceeds half the window or
  /// leaves the master less than [detailPaneMasterMinWidth].
  static double detailPaneUpperFor(double windowWidth) {
    final roomMax = windowWidth / 2;
    final masterMax = windowWidth - detailPaneMasterMinWidth;
    return [
      detailPaneMaxWidth,
      roomMax,
      masterMax,
    ].reduce((a, b) => a < b ? a : b).clamp(0, detailPaneMaxWidth).toDouble();
  }

  static double clampDetailPaneWidth(double width, double windowWidth) {
    final upper = detailPaneUpperFor(windowWidth);
    final lower = upper < detailPaneMinWidth ? upper : detailPaneMinWidth;
    return width.clamp(lower, upper).toDouble();
  }

  static const double r1 = 3;
  static const double r2 = 5;
  static const double r3 = 6;
  static const double r4 = 7;
  static const double r5 = 8;
  static const double r6 = 10;
  static const double r7 = 18;
}

/// The one motion scale for the whole R9 surface: micro state changes, in-shell
/// page switches, picker/pager slides and modal sheets/dialogs. Every custom
/// animation and route transition reads these constants, and [reduce] turns
/// them all into instant cuts when the platform asks for reduced motion.
abstract final class R9Motion {
  /// Buttons, pills, switches, checks, chevrons and other state changes.
  static const Duration fast = Duration(milliseconds: 140);

  /// In-shell page switches, calendar/picker pager slides and editor pages.
  static const Duration page = Duration(milliseconds: 220);

  /// The outgoing half of a page switch.
  static const Duration pageOut = Duration(milliseconds: 160);

  /// Bottom-sheet enter and exit.
  static const Duration sheetIn = Duration(milliseconds: 200);
  static const Duration sheetOut = Duration(milliseconds: 140);

  /// Modal dialog enter and exit.
  static const Duration dialog = Duration(milliseconds: 150);

  static const Curve enter = Curves.easeOutCubic;
  static const Curve exit = Curves.easeInCubic;

  /// True when the platform asks for reduced motion.
  static bool reduce(BuildContext context) =>
      MediaQuery.maybeOf(context)?.disableAnimations ?? false;

  /// Collapses an animation duration to zero when the platform asks for
  /// reduced motion.
  static Duration of(BuildContext context, Duration duration) =>
      reduce(context) ? Duration.zero : duration;

  /// Sheet animation style, or no animation under reduced motion.
  static AnimationStyle sheetStyle(BuildContext context) => reduce(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: sheetIn, reverseDuration: sheetOut);

  /// Dialog animation style, or no animation under reduced motion.
  static AnimationStyle dialogStyle(BuildContext context) => reduce(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(duration: dialog, reverseDuration: dialog);
}

extension R9Context on BuildContext {
  /// The Direction C token set installed by the R9 theme.
  DsColors get r9 => Theme.of(this).extension<DsColors>() ?? DsColors.light;

  bool get r9Desktop =>
      MediaQuery.sizeOf(this).width >= R9Size.desktopBreakpoint;

  /// Desktop chrome below the narrow-desktop breakpoint: the Today header steps
  /// its date down to 26px and drops the clock there (prototype `@media
  /// (max-width:1180px)`).
  bool get r9NarrowDesktop {
    final width = MediaQuery.sizeOf(this).width;
    return width >= R9Size.desktopBreakpoint && width < R9Size.narrowDesktop;
  }

  bool get r9Dark => Theme.of(this).brightness == Brightness.dark;
}

/// Prototype vocabulary on top of the existing Direction C token set: the CSS
/// calls these `--muted` and `--ok`, while `DsColors` names the same values
/// `ink3` and `success`.
extension R9DsColors on DsColors {
  Color get muted => ink3;
  Color get ok => success;
}

/// One glyph per product concept.
///
/// The same concept must wear the same symbol everywhere: a calendar for an
/// event, a clock for a planned block, an alarm for a deadline. Using a
/// checkbox for "plan" read as "complete", and a clock for "deadline" read as
/// "time of day", so the detail pane, composer, calendar toolbar and rows all
/// disagreed about what the user was looking at.
abstract final class R9Icons {
  /// 日程 — a calendar entry.
  static const event = Icons.event_outlined;

  /// 待办 — a to-do record itself.
  static const todo = Icons.checklist;

  /// 计划执行 — a time block reserved to work on a to-do.
  static const plan = Icons.schedule;

  /// 截止时间 — the instant a to-do must be done by.
  static const deadline = Icons.alarm;

  /// 提醒 — a notification before the deadline.
  static const reminder = Icons.notifications_none;

  /// 优先级 — importance, coloured by level.
  static const priority = Icons.flag;

  /// 重复 — a recurring series.
  static const repeat = Icons.repeat;
}

/// The accent a priority level wears. High reads urgent, medium cautionary,
/// low quiet, and none is neutral — one mapping shared by every surface.
Color r9PriorityTone(DsColors colors, int level) => switch (level) {
  3 => colors.danger,
  2 => colors.warn,
  _ => colors.ink3,
};

/// Importance also has a shape, not only a colour: high wears the filled flag,
/// medium a half-flag, low the outline. That keeps "important" legible beside
/// the clock/red treatment that means "overdue" and keeps the two from being
/// read as the same signal.
IconData r9PriorityIcon(int level) => switch (level) {
  3 => Icons.flag,
  2 => Icons.flag_outlined,
  _ => Icons.outlined_flag,
};
