import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/providers/events_provider.dart';
import '../../../../domain/providers/task_allocations_provider.dart';
import '../../../../l10n/r9_strings.dart';
import '../../data.dart';
import '../../format.dart';
import '../../primitives.dart';
import '../../tokens.dart';

/// The four date surfaces from the frozen prototype (`pickers.js`).
///
/// They deliberately do not share one contract:
///  * browse writes immediately and never touches data;
///  * deadline / plan / event-time are drafts — only Apply writes.
///
/// Keeping them separate is what stops "look at another day" from silently
/// changing a deadline, which is the bug the prototype was built to avoid.

// ── Shared pieces ────────────────────────────────────────────────────────

bool _overlapsDay(DateTime start, DateTime end, DateTime day) {
  final dayStart = DateTime(day.year, day.month, day.day);
  final dayEnd = DateTime(day.year, day.month, day.day + 1);
  return start.isBefore(dayEnd) && end.isAfter(dayStart);
}

class _PickerShell extends StatelessWidget {
  const _PickerShell({
    required this.title,
    required this.child,
    this.footer,
    this.note,
  });

  final String title;
  final Widget child;
  final Widget? footer;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 380,
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        child: Material(
          color: ds.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ds.r(R9Size.r6)),
            side: BorderSide(color: ds.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: R9Type.sheetTitle.copyWith(color: ds.ink),
                      ),
                    ),
                    R9IconButton(
                      icon: Icons.close,
                      iconSize: 15,
                      tooltip: r9s.close,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(child: SingleChildScrollView(child: child)),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    note!,
                    style: R9Type.micro.copyWith(color: ds.muted, height: 1.6),
                  ),
                ),
              if (footer != null)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: ds.lineSoft)),
                  ),
                  child: footer,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A month grid that always shows six rows, Monday first.
///
/// Two levels only: the month grid, and a year overview made of twelve mini
/// month calendars that swipes sideways between years. Selecting a mini month
/// returns straight to that month's day grid.
class _MonthGrid extends StatefulWidget {
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.onSelect,
    this.marks,
    this.onMonthChanged,
    this.startInYearView = false,
  });

  final DateTime month;
  final DateTime? selected;
  final ValueChanged<DateTime> onSelect;

  /// Dates that carry content, drawn as a small dot.
  final Set<DateTime>? marks;
  final ValueChanged<DateTime>? onMonthChanged;

  /// Open on the year overview instead of the day grid.
  final bool startInYearView;

  @override
  State<_MonthGrid> createState() => _MonthGridState();
}

enum _MonthGridPanel { days, years }

class _MonthGridState extends State<_MonthGrid> {
  static const int _yearOffset = 1900;
  static const int _yearPageCount = 6000;
  static const int _monthOffsetYear = 1900;
  /// A mini cell is ~13dp wide, so a two-digit date is fitted to the cell
  /// instead of wrapping into a second, clipped line.
  ///
  /// The 12-month overview must stay inside the browse dialog
  /// (0.9 * screen height) without scrolling on a 360x800 phone. Below the
  /// dialog's title row the scroll view leaves 615/596/595dp at text scale
  /// 1.0/1.12/1.25; the quick chips take 52dp above the grid, the year header
  /// 48dp and the spacer 8dp, leaving 507/488/487dp for the pager (the year
  /// page adds 2dp padding above and below, counted in the +4). Rows give way
  /// as the scale rises (17dp down to the scaled digit line 11 * scale + 2dp
  /// cell margin), keeping the pager at 506/488/488dp. Past 1.25 the grid
  /// keeps its glyphs and the dialog scrolls instead.
  static double _miniRowHeightFor(TextScaler scaler) {
    final f = scaler.scale(1);
    final fit = 17 - 7 * (f - 1);
    final glyph = 11 * f + 2;
    return (fit > glyph ? fit : glyph).clamp(0.0, 26.0);
  }

  static double _miniTitleHeightFor(TextScaler scaler) =>
      (12.5 * scaler.scale(1) * 1.45).clamp(20.0, 32.0);
  static double _miniMonthHeightFor(TextScaler scaler) =>
      _miniTitleHeightFor(scaler) + 6 * _miniRowHeightFor(scaler);
  static const double _miniRowGap = 5;
  static double _yearViewHeightFor(TextScaler scaler) =>
      _miniMonthHeightFor(scaler) * 4 + _miniRowGap * 3 + 4;

  late DateTime _month;
  late _MonthGridPanel _panel;
  late int _visibleYear;
  bool _yearIsRoot = false;
  bool _cameFromDays = false;
  PageController? _yearController;
  PageController? _monthController;

  int _pageForYear(int year) =>
      (year - _yearOffset).clamp(0, _yearPageCount - 1);
  int _yearFromPage(int page) => page + _yearOffset;

  int _pageForMonth(DateTime month) =>
      (month.year - _monthOffsetYear) * 12 + (month.month - 1);
  DateTime _monthFromPage(int page) =>
      DateTime(_monthOffsetYear + page ~/ 12, page % 12 + 1);

  @override
  void initState() {
    super.initState();
    _month = r9StartOfMonth(widget.month);
    _visibleYear = _month.year;
    _panel = widget.startInYearView
        ? _MonthGridPanel.years
        : _MonthGridPanel.days;
    _yearIsRoot = widget.startInYearView;
    _monthController = PageController(initialPage: _pageForMonth(_month));
    if (_panel == _MonthGridPanel.years) {
      _yearController = PageController(initialPage: _pageForYear(_visibleYear));
    }
  }

  @override
  void didUpdateWidget(covariant _MonthGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.month != widget.month) {
      final month = r9StartOfMonth(widget.month);
      _month = month;
      _visibleYear = month.year;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_panel == _MonthGridPanel.days) {
          _monthController?.jumpToPage(_pageForMonth(_month));
        } else {
          _yearController?.jumpToPage(_pageForYear(_visibleYear));
        }
      });
    }
  }

  @override
  void dispose() {
    _yearController?.dispose();
    _monthController?.dispose();
    super.dispose();
  }

  bool get _reduceMotion => R9Motion.reduce(context);

  void _replaceMonthController(DateTime month) {
    final old = _monthController;
    _monthController = PageController(initialPage: _pageForMonth(month));
    old?.dispose();
  }

  void _openYears() {
    final old = _yearController;
    _yearController = PageController(initialPage: _pageForYear(_month.year));
    old?.dispose();
    setState(() {
      _visibleYear = _month.year;
      _yearIsRoot = false;
      _cameFromDays = true;
      _panel = _MonthGridPanel.years;
    });
  }

  void _returnToDays() {
    _replaceMonthController(_month);
    setState(() {
      _panel = _MonthGridPanel.days;
      _cameFromDays = false;
    });
  }

  void _chooseMonth(int year, int month) {
    final target = DateTime(year, month);
    _replaceMonthController(target);
    setState(() {
      _month = target;
      _visibleYear = year;
      _panel = _MonthGridPanel.days;
      _yearIsRoot = false;
      _cameFromDays = false;
    });
    widget.onMonthChanged?.call(_month);
  }

  void _step(int months) {
    final target = _pageForMonth(_month) + months;
    final controller = _monthController;
    if (controller == null || !controller.hasClients) {
      final next = r9AddMonths(_month, months);
      setState(() => _month = next);
      widget.onMonthChanged?.call(next);
      return;
    }
    if (_reduceMotion) {
      controller.jumpToPage(target);
    } else {
      controller.animateToPage(
        target,
        duration: R9Motion.page,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _jumpToMonth(DateTime month) {
    if (month == _month) return;
    final controller = _monthController;
    if (controller == null || !controller.hasClients) {
      setState(() => _month = month);
      widget.onMonthChanged?.call(month);
      return;
    }
    final target = _pageForMonth(month);
    if (_reduceMotion) {
      controller.jumpToPage(target);
    } else {
      controller.animateToPage(
        target,
        duration: R9Motion.page,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _stepYear(int delta) {
    final target = _visibleYear + delta;
    if (target < _yearOffset || target > _yearOffset + _yearPageCount - 1) {
      return;
    }
    final controller = _yearController;
    if (controller == null || !controller.hasClients) {
      setState(() => _visibleYear = target);
      return;
    }
    final page = _pageForYear(target);
    if (_reduceMotion) {
      controller.jumpToPage(page);
    } else {
      controller.animateToPage(
        page,
        duration: R9Motion.page,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _jumpToYear(int year) {
    if (year == _visibleYear) return;
    final controller = _yearController;
    if (controller == null || !controller.hasClients) {
      setState(() => _visibleYear = year);
      return;
    }
    final page = _pageForYear(year);
    if (_reduceMotion) {
      controller.jumpToPage(page);
    } else {
      controller.animateToPage(
        page,
        duration: R9Motion.page,
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _goToday() {
    final today = r9Day(DateTime.now());
    if (_panel == _MonthGridPanel.years) {
      _jumpToYear(today.year);
    } else {
      _jumpToMonth(r9StartOfMonth(today));
    }
  }

  void _back() {
    if (_panel == _MonthGridPanel.days) return;
    if (_cameFromDays) {
      _returnToDays();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final canPop = _panel == _MonthGridPanel.days
        ? true
        : _yearIsRoot || !_cameFromDays;
    return PopScope(
      canPop: canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _back();
      },
      child: switch (_panel) {
        _MonthGridPanel.days => _buildDays(context, ds),
        _MonthGridPanel.years => _buildYears(context, ds),
      },
    );
  }

  Widget _panelHeader(
    BuildContext context,
    String label, {
    required VoidCallback onPrevious,
    required VoidCallback onNext,
    required String previousTooltip,
    required String nextTooltip,
    VoidCallback? onTitleTap,
    Widget? action,
  }) {
    final ds = context.r9;
    final title = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: R9Type.rowTitle.copyWith(
        fontWeight: FontWeight.w600,
        color: ds.ink,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          if (action != null) const SizedBox(width: 32),
          R9IconButton(
            icon: Icons.chevron_left,
            iconSize: 17,
            tooltip: previousTooltip,
            onPressed: onPrevious,
          ),
          Expanded(
            child: Center(
              child: onTitleTap == null
                  ? title
                  : InkWell(
                      onTap: onTitleTap,
                      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: title),
                            const SizedBox(width: 4),
                            Icon(Icons.expand_more, size: 14, color: ds.muted),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
          R9IconButton(
            icon: Icons.chevron_right,
            iconSize: 17,
            tooltip: nextTooltip,
            onPressed: onNext,
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _buildDays(BuildContext context, DsColors ds) {
    final today = r9Day(DateTime.now());
    final controller = _monthController!;
    final atTodayMonth =
        _month.year == today.year && _month.month == today.month;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _panelHeader(
          context,
          r9MonthLabel(_month),
          onPrevious: () => _step(-1),
          onNext: () => _step(1),
          previousTooltip: r9s.previousMonth,
          nextTooltip: r9s.nextMonth,
          onTitleTap: _openYears,
          action: atTodayMonth
              ? null
              : R9IconButton(
                  icon: Icons.today_outlined,
                  iconSize: 17,
                  tooltip: r9s.today,
                  onPressed: _goToday,
                ),
        ),
        SizedBox(
          height: 272,
          child: PageView.builder(
            key: const ValueKey('month-days-pager'),
            controller: controller,
            allowImplicitScrolling: true,
            onPageChanged: (page) {
              final month = _monthFromPage(page);
              if (month == _month) return;
              setState(() => _month = month);
              widget.onMonthChanged?.call(month);
            },
            itemBuilder: (context, page) =>
                _buildMonthPage(context, ds, _monthFromPage(page), today),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildMonthPage(
    BuildContext context,
    DsColors ds,
    DateTime month,
    DateTime today,
  ) {
    final grid = r9MonthGrid(month);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                Expanded(
                  child: Center(
                    child: Text(
                      r9WeekdayNarrow(DateTime(2024, 1, 1 + i)),
                      style: R9Type.micro.copyWith(color: ds.faint),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              for (var row = 0; row < 6; row++)
                Row(
                  children: [
                    for (var col = 0; col < 7; col++)
                      Expanded(
                        child: _cell(
                          context,
                          month,
                          grid[row * 7 + col],
                          today,
                          ds,
                        ),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildYears(BuildContext context, DsColors ds) {
    final today = r9Day(DateTime.now());
    final controller = _yearController!;
    final scaler = MediaQuery.textScalerOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _panelHeader(
          context,
          r9YearLabel(_visibleYear),
          onPrevious: () => _stepYear(-1),
          onNext: () => _stepYear(1),
          previousTooltip: r9s.previousYear,
          nextTooltip: r9s.nextYear,
          action: _visibleYear == today.year
              ? null
              : R9IconButton(
                  icon: Icons.today_outlined,
                  iconSize: 17,
                  tooltip: r9s.today,
                  onPressed: _goToday,
                ),
        ),
        SizedBox(
          height: _yearViewHeightFor(scaler),
          child: PageView.builder(
            key: const ValueKey('year-overview-pager'),
            controller: controller,
            allowImplicitScrolling: true,
            itemCount: _yearPageCount,
            onPageChanged: (page) {
              final year = _yearFromPage(page);
              if (year == _visibleYear) return;
              setState(() => _visibleYear = year);
            },
            itemBuilder: (context, page) =>
                _buildYearPage(context, ds, scaler, _yearFromPage(page), today),
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildYearPage(
    BuildContext context,
    DsColors ds,
    TextScaler scaler,
    int year,
    DateTime today,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < 4; row++)
            Padding(
              padding: EdgeInsets.only(
                bottom: row == 3 ? 0 : _miniRowGap,
              ),
              child: Row(
                children: [
                  for (var col = 0; col < 3; col++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: _miniMonth(
                          context,
                          ds,
                          scaler,
                          year,
                          row * 3 + col + 1,
                          today,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _miniMonth(
    BuildContext context,
    DsColors ds,
    TextScaler scaler,
    int year,
    int month,
    DateTime today,
  ) {
    final monthDate = DateTime(year, month);
    final grid = r9MonthGrid(monthDate);
    final selectedDay = widget.selected ?? _month;
    final isCurrentMonth = _month.year == year && _month.month == month;
    final rowHeight = _miniRowHeightFor(scaler);
    return Semantics(
      button: true,
      label: r9MonthLabel(monthDate),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _chooseMonth(year, month),
        child: SizedBox(
          height: _miniMonthHeightFor(scaler),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: _miniTitleHeightFor(scaler),
                child: Center(
                  child: Text(
                    r9MonthShort(monthDate),
                    style: R9Type.meta.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isCurrentMonth ? ds.primary : ds.ink,
                    ),
                  ),
                ),
              ),
              for (var row = 0; row < 6; row++)
                SizedBox(
                  height: rowHeight,
                  child: Row(
                    children: [
                      for (var col = 0; col < 7; col++)
                        Expanded(
                          child: _miniCell(
                            ds,
                            rowHeight,
                            grid[row * 7 + col],
                            monthDate,
                            today,
                            selectedDay,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniCell(
    DsColors ds,
    double rowHeight,
    DateTime day,
    DateTime month,
    DateTime today,
    DateTime selectedDay,
  ) {
    final selected = r9SameDay(selectedDay, day);
    final isToday = r9SameDay(today, day);
    final outside = day.month != month.month;
    final color = selected
        ? ds.bg
        : outside
        ? (ds.isDark ? ds.muted : ds.faint)
        : isToday
        ? ds.primary
        : ds.ink2;
    return Container(
      height: rowHeight,
      margin: const EdgeInsets.all(1),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected
            ? ds.ink
            : isToday && !outside
            ? ds.primary.withValues(alpha: 0.10)
            : null,
        borderRadius: BorderRadius.circular(3),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '${day.day}',
          maxLines: 1,
          softWrap: false,
          style: R9Type.micro.copyWith(
            fontSize: 11,
            height: 1,
            color: color,
            fontWeight: selected || isToday ? FontWeight.w600 : FontWeight.w400,
          ),
          textHeightBehavior: const TextHeightBehavior(
            applyHeightToFirstAscent: false,
            applyHeightToLastDescent: false,
          ),
        ),
      ),
    );
  }

  Widget _cell(
    BuildContext context,
    DateTime month,
    DateTime day,
    DateTime today,
    DsColors ds,
  ) {
    final selected =
        widget.selected != null && r9SameDay(widget.selected!, day);
    final isToday = r9SameDay(today, day);
    final outside = day.month != month.month;
    final marked = widget.marks?.any((m) => r9SameDay(m, day)) ?? false;
    return GestureDetector(
      onTap: () => widget.onSelect(day),
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 40,
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: selected ? ds.ink : Colors.transparent,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
          border: isToday && !selected
              ? Border.all(color: ds.primary.withValues(alpha: 0.6))
              : null,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Text(
              '${day.day}',
              style: R9Type.fieldValue.copyWith(
                color: selected
                    ? ds.bg
                    : outside
                    ? ds.faint.withValues(alpha: 0.6)
                    : ds.ink2,
                fontWeight: isToday ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (marked && !selected)
              Positioned(
                bottom: 4,
                child: Container(
                  width: 3,
                  height: 3,
                  decoration: BoxDecoration(
                    color: ds.primary,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Widget _quickRow(BuildContext context, List<(String, VoidCallback)> actions) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final (label, onTap) in actions)
          R9Chip(label: label, onTap: onTap),
      ],
    ),
  );
}

// ── Browse picker: immediate, read-only ──────────────────────────────────

Future<DateTime?> showR9BrowsePicker(
  BuildContext context, {
  required DateTime initial,
  Set<DateTime>? marks,
}) {
  return showDialog<DateTime>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (dialogContext) => _PickerShell(
      title: r9s.jumpToDate,
      note: r9s.browsePickerNote,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _quickRow(dialogContext, [
            (
              r9s.today,
              () => Navigator.of(dialogContext).pop(r9Day(DateTime.now())),
            ),
            (
              r9s.tomorrow,
              () => Navigator.of(
                dialogContext,
              ).pop(r9AddDays(r9Day(DateTime.now()), 1)),
            ),
            (
              r9s.nextMonday,
              () => Navigator.of(dialogContext).pop(
                r9AddDays(
                  r9Day(DateTime.now()),
                  7 - ((DateTime.now().weekday + 6) % 7),
                ),
              ),
            ),
          ]),
          _MonthGrid(
            month: initial,
            selected: initial,
            marks: marks,
            startInYearView: true,
            onSelect: (day) => Navigator.of(dialogContext).pop(r9Day(day)),
          ),
        ],
      ),
    ),
  );
}

// ── Deadline picker: draft, Apply writes ─────────────────────────────────

class R9DueValue {
  const R9DueValue(this.date, this.hasTime);
  const R9DueValue.none() : date = null, hasTime = false;

  final DateTime? date;
  final bool hasTime;

  bool get isEmpty => date == null;
}

Future<R9DueValue?> showR9DuePicker(
  BuildContext context, {
  required R9DueValue initial,
  required DateTime base,
}) {
  return showDialog<R9DueValue>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (_) => _DuePicker(initial: initial, base: base),
  );
}

class _DuePicker extends StatefulWidget {
  const _DuePicker({required this.initial, required this.base});

  final R9DueValue initial;
  final DateTime base;

  @override
  State<_DuePicker> createState() => _DuePickerState();
}

class _DuePickerState extends State<_DuePicker> {
  late DateTime? _date = widget.initial.date;
  late bool _hasTime = widget.initial.hasTime;
  late DateTime _month = widget.initial.date ?? widget.base;
  late DateTime _time = widget.initial.date != null && widget.initial.hasTime
      ? widget.initial.date!
      : DateTime(widget.base.year, widget.base.month, widget.base.day, 17);

  void _setDate(DateTime day) {
    setState(() {
      _date = day;
      _month = day;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final today = r9Day(DateTime.now());
    return _PickerShell(
      title: r9s.duePickerTitle,
      note: r9s.duePickerNote,
      footer: Row(
        children: [
          if (_date != null)
            R9Button(
              label: r9s.clearDue,
              variant: R9ButtonVariant.ghost,
              onPressed: () =>
                  Navigator.of(context).pop(const R9DueValue.none()),
            ),
          const Spacer(),
          R9Button(
            label: r9s.cancel,
            variant: R9ButtonVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          R9Button(
            label: r9s.apply,
            variant: R9ButtonVariant.primary,
            onPressed: () {
              final day = _date;
              if (day == null) return;
              final value = _hasTime
                  ? DateTime(
                      day.year,
                      day.month,
                      day.day,
                      _time.hour,
                      _time.minute,
                    )
                  : DateTime(day.year, day.month, day.day);
              Navigator.of(context).pop(R9DueValue(value, _hasTime));
            },
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _quickRow(context, [
            (r9s.today, () => _setDate(today)),
            (r9s.tomorrow, () => _setDate(r9AddDays(today, 1))),
            (
              r9s.thisWeekend,
              () => _setDate(r9AddDays(today, (6 - today.weekday + 7) % 7)),
            ),
            (
              r9s.nextMonday,
              () => _setDate(r9AddDays(today, 7 - ((today.weekday + 6) % 7))),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: R9Segmented<bool>(
                value: _hasTime,
                onChanged: (value) => setState(() => _hasTime = value),
                options: [
                  R9SegmentedOption(false, r9s.dateOnlyLabel),
                  R9SegmentedOption(true, r9s.dateAndTimeLabel),
                ],
              ),
            ),
          ),
          if (_hasTime)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Icon(R9Icons.deadline, size: 13, color: ds.faint),
                  const SizedBox(width: 6),
                  R9Chip(
                    label: r9Clock(_time),
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.fromDateTime(_time),
                      );
                      if (picked == null) return;
                      setState(() {
                        _time = DateTime(
                          _time.year,
                          _time.month,
                          _time.day,
                          picked.hour,
                          picked.minute,
                        );
                      });
                    },
                  ),
                ],
              ),
            ),
          const SizedBox(height: 4),
          _MonthGrid(
            month: _month,
            selected: _date,
            onSelect: _setDate,
            onMonthChanged: (month) => _month = month,
          ),
        ],
      ),
    );
  }
}

// ── Plan (schedule) picker: draft, busy list, cross-day ──────────────────

class R9PlanValue {
  const R9PlanValue({
    required this.date,
    required this.start,
    required this.end,
  });

  final DateTime date;
  final DateTime start;
  final DateTime end;
}

Future<R9PlanValue?> showR9SchedulePicker(
  BuildContext context,
  WidgetRef ref, {
  required DateTime date,
  DateTime? start,
  DateTime? end,
  int? excludeAllocationId,
}) {
  return showDialog<R9PlanValue>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (_) => _SchedulePicker(
      initialDate: date,
      initialStart: start,
      initialEnd: end,
      excludeAllocationId: excludeAllocationId,
    ),
  );
}

class _SchedulePicker extends ConsumerStatefulWidget {
  const _SchedulePicker({
    required this.initialDate,
    this.initialStart,
    this.initialEnd,
    this.excludeAllocationId,
  });

  final DateTime initialDate;
  final DateTime? initialStart;
  final DateTime? initialEnd;
  final int? excludeAllocationId;

  @override
  ConsumerState<_SchedulePicker> createState() => _SchedulePickerState();
}

class _SchedulePickerState extends ConsumerState<_SchedulePicker> {
  late DateTime _date = r9Day(widget.initialDate);
  late DateTime? _start = widget.initialStart;
  late int _minutes = widget.initialStart != null && widget.initialEnd != null
      ? widget.initialEnd!.difference(widget.initialStart!).inMinutes
      : 60;
  late DateTime _month = r9Day(widget.initialDate);
  String? _error;

  DateTime? get _end => _start?.add(Duration(minutes: _minutes));

  bool get _crossesMidnight =>
      _start != null && _end != null && !r9SameDay(_start!, _end!);

  void _pickStart(TimeOfDay time) {
    setState(() {
      _start = DateTime(
        _date.year,
        _date.month,
        _date.day,
        time.hour,
        time.minute,
      );
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final start = _start;
    final end = _end;
    final day = r9Day(_date);
    final nextDay = r9AddDays(day, 1);
    final calendars = ref.watch(r9CalendarsProvider);
    final allocations =
        (ref
            .watch(taskAllocationsInDateRangeProvider(r9RangeKey(day, nextDay)))
            .valueOrNull
            ?.where((item) => item.allocation.id != widget.excludeAllocationId)
            .toList()) ??
        const <TaskAllocationCalendarItem>[];
    final events = r9ExpandEvents(
      ref
              .watch(
                eventCandidatesInDateRangeProvider(r9RangeKey(day, nextDay)),
              )
              .valueOrNull ??
          const [],
      day,
      nextDay,
      calendars,
      context,
    );
    // Occupancy is events *and* plans: a slot can be free of task plans and
    // still sit inside a meeting. Showing both is what makes the suggestion
    // safe; taking only the first five plans hid the rest of the day.
    final busy = <({DateTime start, DateTime end, String title, Color color})>[
      for (final item in allocations)
        (
          start: item.allocation.startAt.toLocal(),
          end: item.allocation.endAt.toLocal(),
          title: item.todo.summary,
          color: r9CalendarColor(calendars, item.todo.calendarId, context),
        ),
      for (final event in events)
        if (_overlapsDay(event.start, event.end, day))
          (
            start: event.start,
            end: event.end,
            title: event.title,
            color:
                event.color ??
                r9CalendarColor(calendars, event.calendarId, context),
          ),
    ]..sort((a, b) => a.start.compareTo(b.start));
    return _PickerShell(
      title: r9s.schedulePickerTitle,
      note: r9s.schedulePickerNote,
      footer: Row(
        children: [
          const Spacer(),
          R9Button(
            label: r9s.cancel,
            variant: R9ButtonVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          R9Button(
            label: r9s.apply,
            variant: R9ButtonVariant.primary,
            onPressed: () {
              final from = _start;
              final to = _end;
              if (from == null || to == null) {
                setState(() => _error = r9s.pickStartFirst);
                return;
              }
              if (!to.isAfter(from)) {
                setState(() => _error = r9s.endBeforeStart);
                return;
              }
              Navigator.of(
                context,
              ).pop(R9PlanValue(date: _date, start: from, end: to));
            },
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                R9Chip(
                  label: '${r9Md(_date)} ${r9WeekdayShort(_date)}',
                  icon: Icons.calendar_today_outlined,
                ),
                R9Chip(
                  label: start == null ? r9s.start : r9Clock(start),
                  icon: R9Icons.event,
                  selected: start != null,
                  onTap: () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: start == null
                          ? const TimeOfDay(hour: 9, minute: 0)
                          : TimeOfDay.fromDateTime(start),
                    );
                    if (picked != null) _pickStart(picked);
                  },
                ),
                Text('–', style: R9Type.meta.copyWith(color: ds.faint)),
                R9Chip(
                  label: end == null
                      ? r9s.end
                      : '${r9Clock(end)}${_crossesMidnight ? ' +1' : ''}',
                  icon: Icons.timelapse,
                  selected: end != null,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final minutes in const [30, 60, 90, 120, 240])
                  R9Chip(
                    label: r9s.durationMinutes(minutes),
                    selected: _minutes == minutes,
                    onTap: () => setState(() {
                      _minutes = minutes;
                      _error = null;
                    }),
                  ),
                if (_crossesMidnight)
                  R9Chip(label: r9s.crossesMidnight, tone: R9ChipTone.warn),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                _error!,
                style: R9Type.meta.copyWith(color: ds.danger),
              ),
            ),
          if (busy.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                r9s.busyToday,
                style: R9Type.micro.copyWith(
                  color: ds.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            for (final item in busy)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 3, 16, 3),
                child: Row(
                  children: [
                    R9Dot(color: item.color, size: 6),
                    const SizedBox(width: 6),
                    Text(
                      '${r9Clock(item.start)}'
                      '–${r9Clock(item.end)}',
                      style: R9Type.micro.copyWith(color: ds.faint),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        item.title,
                        overflow: TextOverflow.ellipsis,
                        style: R9Type.micro.copyWith(color: ds.ink2),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 4),
          _MonthGrid(
            month: _month,
            selected: _date,
            onSelect: (day) => setState(() {
              _date = day;
              _month = day;
              if (_start != null) {
                _start = DateTime(
                  day.year,
                  day.month,
                  day.day,
                  _start!.hour,
                  _start!.minute,
                );
              }
            }),
            onMonthChanged: (month) => _month = month,
          ),
        ],
      ),
    );
  }
}

// ── Event time picker: draft, all-day, cross-day ─────────────────────────

class R9EventTimeValue {
  const R9EventTimeValue({
    required this.start,
    required this.end,
    required this.allDay,
  });

  final DateTime start;
  final DateTime end;
  final bool allDay;
}

Future<R9EventTimeValue?> showR9EventTimePicker(
  BuildContext context, {
  required DateTime start,
  required DateTime end,
  required bool allDay,
  required DateTime base,
}) {
  return showDialog<R9EventTimeValue>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    barrierColor: context.r9.scrim,
    builder: (_) => _EventTimePicker(
      initialStart: start,
      initialEnd: end,
      initialAllDay: allDay,
      base: base,
    ),
  );
}

/// Calendar-day span between [start] and inclusive [endDay], immune to DST
/// transitions (a 23-hour spring-forward gap between civil dates still counts
/// as 1 day).
int r9AllDayDaySpan(DateTime start, DateTime endDay) {
  final startUtc = DateTime.utc(start.year, start.month, start.day);
  final endUtc = DateTime.utc(endDay.year, endDay.month, endDay.day);
  return endUtc.difference(startUtc).inDays.clamp(0, 3650);
}

class _EventTimePicker extends StatefulWidget {
  const _EventTimePicker({
    required this.initialStart,
    required this.initialEnd,
    required this.initialAllDay,
    required this.base,
  });

  final DateTime initialStart;
  final DateTime initialEnd;
  final bool initialAllDay;
  final DateTime base;

  @override
  State<_EventTimePicker> createState() => _EventTimePickerState();
}

class _EventTimePickerState extends State<_EventTimePicker> {
  late DateTime _start = widget.initialStart;
  late DateTime _end = widget.initialEnd;
  late bool _allDay = widget.initialAllDay;
  late DateTime _month = widget.initialStart;
  String? _error;

  bool get _crossesMidnight => !_allDay && !r9SameDay(_start, _end);

  int get _durationMinutes => _end.difference(_start).inMinutes;

  /// Last day an all-day range covers. All-day ends are stored as the exclusive
  /// midnight after the final day (the shape iCalendar and the event editor
  /// use), so the final day is one minute before the end.
  DateTime get _allDayEnd => r9Day(_end.subtract(const Duration(minutes: 1)));

  int get _allDayDays => r9AllDayDaySpan(_start, _allDayEnd);

  void _setDay(DateTime day) {
    final length = _durationMinutes <= 0 ? 60 : _durationMinutes;
    final dayCount = _allDayDays;
    setState(() {
      _start = DateTime(
        day.year,
        day.month,
        day.day,
        _start.hour,
        _start.minute,
      );
      _end = _allDay
          ? r9AddDays(r9Day(day), dayCount + 1)
          : _start.add(Duration(minutes: length));
      _month = day;
      _error = null;
    });
  }

  void _setAllDay(bool value) {
    if (value == _allDay) return;
    setState(() {
      _allDay = value;
      _end = value
          ? r9AddDays(r9Day(_start), 1)
          : _start.add(const Duration(hours: 1));
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final length = _durationMinutes;
    return _PickerShell(
      title: r9s.eventTimeTitle,
      note: _crossesMidnight
          ? '${r9s.crossesMidnight} · ${r9Md(_end)} ${r9Clock(_end)}'
          : null,
      footer: Row(
        children: [
          const Spacer(),
          R9Button(
            label: r9s.cancel,
            variant: R9ButtonVariant.ghost,
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          R9Button(
            label: r9s.apply,
            variant: R9ButtonVariant.primary,
            onPressed: () {
              if (!_allDay && !_end.isAfter(_start)) {
                setState(() => _error = r9s.endBeforeStart);
                return;
              }
              Navigator.of(context).pop(
                R9EventTimeValue(start: _start, end: _end, allDay: _allDay),
              );
            },
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: R9Segmented<bool>(
                value: _allDay,
                onChanged: _setAllDay,
                options: [
                  R9SegmentedOption(false, r9s.timedRange),
                  R9SegmentedOption(true, r9s.allDay),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                R9Chip(
                  label: '${r9Md(_start)} ${r9WeekdayShort(_start)}',
                  icon: Icons.calendar_today_outlined,
                ),
                if (_allDay) ...[
                  Text(' – ', style: R9Type.meta.copyWith(color: ds.faint)),
                  R9Chip(
                    label: '${r9Md(_allDayEnd)} ${r9WeekdayShort(_allDayEnd)}',
                    icon: R9Icons.event,
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _allDayEnd,
                        firstDate: r9Day(_start),
                        lastDate: r9Day(_start).add(const Duration(days: 730)),
                        locale: Localizations.localeOf(context),
                      );
                      if (picked == null) return;
                      setState(() {
                        _end = r9AddDays(r9Day(picked), 1);
                      });
                    },
                  ),
                ],
                if (!_allDay) ...[
                  const SizedBox(width: 6),
                  R9Chip(
                    label: r9Clock(_start),
                    icon: R9Icons.event,
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.fromDateTime(_start),
                      );
                      if (picked == null) return;
                      final length = _durationMinutes <= 0
                          ? 60
                          : _durationMinutes;
                      setState(() {
                        _start = DateTime(
                          _start.year,
                          _start.month,
                          _start.day,
                          picked.hour,
                          picked.minute,
                        );
                        _end = _start.add(Duration(minutes: length));
                        _error = null;
                      });
                    },
                  ),
                  Text(' – ', style: R9Type.meta.copyWith(color: ds.faint)),
                  R9Chip(
                    label: r9Clock(_end),
                    icon: Icons.timelapse,
                    onTap: () async {
                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.fromDateTime(_end),
                      );
                      if (picked == null) return;
                      setState(() {
                        var end = DateTime(
                          _start.year,
                          _start.month,
                          _start.day,
                          picked.hour,
                          picked.minute,
                        );
                        if (!end.isAfter(_start)) {
                          end = end.add(const Duration(days: 1));
                        }
                        _end = end;
                        _error = null;
                      });
                    },
                  ),
                ],
              ],
            ),
          ),
          if (!_allDay)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                length <= 0
                    ? r9s.eventEndAfterStart
                    : r9DurationText(_start, _end),
                style: R9Type.micro.copyWith(
                  color: length <= 0 ? ds.danger : ds.muted,
                ),
              ),
            ),
          const SizedBox(height: 4),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
              child: Text(
                _error!,
                style: R9Type.micro.copyWith(color: ds.danger),
              ),
            ),
          _MonthGrid(
            month: _month,
            selected: _start,
            onSelect: _setDay,
            onMonthChanged: (month) => _month = month,
          ),
        ],
      ),
    );
  }
}
