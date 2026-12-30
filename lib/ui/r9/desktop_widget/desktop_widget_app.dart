import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart' show DsColors;
import '../../../core/theme/app_theme.dart';
import '../../../domain/providers/desktop_widget_provider.dart'
    show
        kDesktopWidgetDefaultOpacityPercent,
        kDesktopWidgetMaxOpacityPercent,
        kDesktopWidgetMinOpacityPercent,
        normalizeDesktopWidgetOpacity;
import '../../../domain/providers/theme_provider.dart'
    show
        AppAccent,
        AppThemeStyle,
        readStoredAccent,
        themeModePrefKey;
import '../../../l10n/r9_desktop_widget_strings.dart';
import '../../../l10n/r9_locale.dart';
import '../format.dart';
import '../primitives.dart';
import '../tokens.dart';
import 'desktop_widget_data.dart';

/// Resize grips the widget exposes to its native host.
enum DesktopWidgetResizeEdge {
  left,
  right,
  top,
  bottom,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
}

/// Everything the floating widget UI needs from its host. The real
/// implementation talks to the runner over the widget MethodChannel and the
/// shared database; tests inject a fake.
abstract interface class DesktopWidgetController implements Listenable {
  bool get alwaysOnTop;

  /// Current authoritative window opacity (25..100 percent) from the host.
  int get opacityPercent;

  /// Increments only when snapshot data or lock state needs reloading, so
  /// pure UI state changes (opacity / pin) never re-query the database.
  int get dataRevision;

  /// Loads the rows for the widget, or a content-free locked placeholder.
  Future<DesktopWidgetSnapshot> loadSnapshot();

  /// Completes `true` when the to-do reached the wanted completion state.
  Future<bool> toggle(DesktopWidgetRow row);

  /// Completes `true` when the quick-add text became a to-do for today.
  Future<bool> quickAdd(String text);

  Future<void> setAlwaysOnTop(bool value);

  /// Continuously updates the native window opacity (25..100 percent).
  /// When [persist] is false, previews the change without asking the main
  /// engine to write SharedPreferences.
  Future<void> setOpacity(int percent, {bool persist = true});

  Future<void> close();

  Future<void> openMain({String? location});

  Future<void> startDrag();

  Future<void> startResize(DesktopWidgetResizeEdge edge);
}

/// Snapshot of appearance and language settings mirrored from the main engine
/// to the floating widget engine.
@immutable
class DesktopWidgetAppearance {
  const DesktopWidgetAppearance({
    required this.locale,
    required this.themeMode,
    required this.accent,
    required this.style,
    required this.textScale,
  });

  final Locale locale;
  final ThemeMode themeMode;
  final AppAccent accent;
  final AppThemeStyle style;
  final double textScale;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DesktopWidgetAppearance &&
          locale == other.locale &&
          themeMode == other.themeMode &&
          accent == other.accent &&
          style == other.style &&
          textScale == other.textScale;

  @override
  int get hashCode => Object.hash(locale, themeMode, accent, style, textScale);
}

/// The widget's whole application: a compact MaterialApp styled with the same
/// R9 tokens as the main window.
class DesktopWidgetApp extends StatelessWidget {
  const DesktopWidgetApp({
    super.key,
    required this.controller,
    this.locale = const Locale('zh'),
    this.themeMode = ThemeMode.system,
    this.accent = AppAccent.terracotta,
    this.style = AppThemeStyle.paper,
    this.textScale = 1.0,
    this.appearanceListenable,
  });

  final DesktopWidgetController controller;
  final Locale locale;
  final ThemeMode themeMode;
  final AppAccent accent;
  final AppThemeStyle style;
  final double textScale;
  final ValueListenable<DesktopWidgetAppearance>? appearanceListenable;

  @override
  Widget build(BuildContext context) {
    final listenable = appearanceListenable;
    if (listenable == null) {
      return _buildMaterialApp(
        DesktopWidgetAppearance(
          locale: locale,
          themeMode: themeMode,
          accent: accent,
          style: style,
          textScale: textScale,
        ),
      );
    }
    return ValueListenableBuilder<DesktopWidgetAppearance>(
      valueListenable: listenable,
      builder: (context, current, _) => _buildMaterialApp(current),
    );
  }


  Widget _buildMaterialApp(DesktopWidgetAppearance current) {
    return MaterialApp(
      title: 'DaySpark',
      debugShowCheckedModeBanner: false,
      locale: current.locale,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh'), Locale('en')],
      theme: AppTheme.light(
        accent: current.accent.light,
        palette: current.style.palette(Brightness.light),
      ),
      darkTheme: AppTheme.dark(
        accent: current.accent.dark,
        palette: current.style.palette(Brightness.dark),
      ),
      themeMode: current.themeMode,
      builder: (context, child) {
        final media = MediaQuery.of(context);
        return MediaQuery(
          data: media.copyWith(
            textScaler: TextScaler.linear(
              (media.textScaler.scale(14) / 14 * current.textScale)
                  .clamp(0.8, 1.4),
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: DesktopWidgetPanel(controller: controller),
    );
  }
}

/// The floating card: header (drag + pin + close), quick add, grouped to-do
/// list, footer (open app) and a bottom-right resize grip.
class DesktopWidgetPanel extends StatefulWidget {
  const DesktopWidgetPanel({super.key, required this.controller});

  final DesktopWidgetController controller;

  @override
  State<DesktopWidgetPanel> createState() => _DesktopWidgetPanelState();
}

class _DesktopWidgetPanelState extends State<DesktopWidgetPanel> {
  final _quickAdd = TextEditingController();
  final _quickAddFocus = FocusNode();
  DesktopWidgetSnapshot? _snapshot;
  bool _locked = false;
  bool _alwaysOnTop = true;
  int _opacityPercent = kDesktopWidgetDefaultOpacityPercent;
  bool _opacityBarVisible = false;
  bool _draggingOpacity = false;
  int _lastDataRevision = 0;
  bool _busy = false;
  bool _adding = false;
  bool _addFailed = false;
  bool _toggleFailed = false;
  String? _pendingKey;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _alwaysOnTop = widget.controller.alwaysOnTop;
    _opacityPercent = normalizeDesktopWidgetOpacity(
      widget.controller.opacityPercent,
    );
    _lastDataRevision = widget.controller.dataRevision;
    widget.controller.addListener(_onHostRefresh);
    _refresh();
  }

  @override
  void dispose() {
    if (_draggingOpacity) {
      _draggingOpacity = false;
      unawaited(widget.controller.setOpacity(_opacityPercent, persist: true));
    }
    widget.controller.removeListener(_onHostRefresh);
    _quickAdd.dispose();
    _quickAddFocus.dispose();
    super.dispose();
  }

  void _onHostRefresh() {
    if (!mounted) return;
    final nextTop = widget.controller.alwaysOnTop;
    final nextOpacity = normalizeDesktopWidgetOpacity(
      widget.controller.opacityPercent,
      fallback: _opacityPercent,
    );
    final nextRevision = widget.controller.dataRevision;
    if (nextTop != _alwaysOnTop || nextOpacity != _opacityPercent) {
      setState(() {
        _alwaysOnTop = nextTop;
        _opacityPercent = nextOpacity;
      });
    }
    if (nextRevision != _lastDataRevision) {
      _lastDataRevision = nextRevision;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    try {
      final snapshot = await widget.controller.loadSnapshot();
      if (!mounted || generation != _generation) return;
      setState(() {
        _snapshot = snapshot;
        _locked = snapshot.locked;
      });
    } on Object catch (error) {
      debugPrint('desktop_widget: load snapshot failed: $error');
    }
  }

  Future<void> _toggle(DesktopWidgetRow row) async {
    if (_busy || _locked) return;
    setState(() {
      _busy = true;
      _pendingKey = row.key;
      _toggleFailed = false;
    });
    final ok = await widget.controller.toggle(row);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingKey = null;
      _toggleFailed = !ok;
    });
    if (ok) await _refresh();
  }

  Future<void> _submitQuickAdd() async {
    final text = _quickAdd.text.trim();
    if (text.isEmpty || _adding || _locked) return;
    setState(() {
      _adding = true;
      _addFailed = false;
    });
    final ok = await widget.controller.quickAdd(text);
    if (!mounted) return;
    setState(() {
      _adding = false;
      _addFailed = !ok;
      if (ok) _quickAdd.clear();
    });
    if (ok) {
      _quickAddFocus.requestFocus();
      await _refresh();
    }
  }

  Future<void> _setOpacity(int percent, {bool persist = true}) async {
    final next = normalizeDesktopWidgetOpacity(
      percent,
      fallback: _opacityPercent,
    );
    final changed = next != _opacityPercent;
    if (!changed && !persist) return;
    if (changed) {
      setState(() => _opacityPercent = next);
    }
    await widget.controller.setOpacity(next, persist: persist);
  }

  Future<void> _togglePin() async {
    final next = !_alwaysOnTop;
    setState(() => _alwaysOnTop = next);
    await widget.controller.setAlwaysOnTop(next);
  }

  Future<void> _close() async {
    await widget.controller.close();
  }

  Future<void> _openMain({String? location}) async {
    await widget.controller.openMain(location: location);
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final t = R9DesktopWidgetStrings(Localizations.localeOf(context));
    return Scaffold(
      backgroundColor: ds.bg,
      body: DecoratedBox(
        decoration: BoxDecoration(
          color: ds.bg,
          border: Border.all(color: ds.line),
          borderRadius: BorderRadius.circular(10),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            children: [
              Column(
                children: [
                  _header(ds, t),
                  _opacityBar(ds, t),
                  _quickAddField(ds, t),
                  Expanded(child: _body(ds, t)),
                  _footer(ds, t),
                ],
              ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Semantics(
                  label: t.resizeHint,
                  child: GestureDetector(
                    key: const ValueKey('desktop-widget:resize'),
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (_) => widget.controller.startResize(
                      DesktopWidgetResizeEdge.bottomRight,
                    ),
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: Icon(
                        Icons.open_in_full,
                        size: 11,
                        color: ds.faint,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(DsColors ds, R9DesktopWidgetStrings t) {
    final now = DateTime.now();
    return GestureDetector(
      key: const ValueKey('desktop-widget:drag'),
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => widget.controller.startDrag(),
      child: Container(
        height: 42,
        padding: const EdgeInsets.only(left: 12, right: 4),
        decoration: BoxDecoration(
          color: ds.surface,
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Row(
          children: [
            Icon(Icons.checklist, size: 15, color: ds.primary),
            const SizedBox(width: 6),
            Text(t.title, style: R9Type.blockTitle.copyWith(color: ds.ink)),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${r9Md(now)} · ${r9WeekdayShort(now)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: R9Type.meta.copyWith(color: ds.muted),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            R9IconButton(
              key: const ValueKey('desktop-widget:opacity'),
              icon: Icons.opacity,
              tooltip: t.opacityControlLabel,
              active: _opacityBarVisible || _opacityPercent < kDesktopWidgetMaxOpacityPercent,
              onPressed: () =>
                  setState(() => _opacityBarVisible = !_opacityBarVisible),
              size: 32,
              iconSize: 15,
            ),
            R9IconButton(
              key: const ValueKey('desktop-widget:pin'),
              icon: _alwaysOnTop ? Icons.push_pin : Icons.push_pin_outlined,
              tooltip: _alwaysOnTop ? t.unpin : t.pin,
              onPressed: _togglePin,
              size: 32,
              iconSize: 15,
            ),
            R9IconButton(
              key: const ValueKey('desktop-widget:close'),
              icon: Icons.close,
              tooltip: t.hide,
              onPressed: _close,
              size: 32,
              iconSize: 16,
            ),
          ],
        ),
      ),
    );
  }

  Widget _opacityBar(DsColors ds, R9DesktopWidgetStrings t) {
    if (!_opacityBarVisible) return const SizedBox.shrink();
    const min = kDesktopWidgetMinOpacityPercent;
    const max = kDesktopWidgetMaxOpacityPercent;
    return Semantics(
      label: t.opacityControlLabel,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 5, 10, 4),
        decoration: BoxDecoration(
          color: ds.surface2,
          border: Border(bottom: BorderSide(color: ds.lineSoft)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.opacityLabel,
                      style: R9Type.micro.copyWith(fontSize: 11, color: ds.muted),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      t.opacityPercent(_opacityPercent),
                      key: const ValueKey('desktop-widget:opacity-value'),
                      style: R9Type.micro.copyWith(
                        fontSize: 11,
                        color: ds.ink,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
                TextButton(
                  key: const ValueKey('desktop-widget:opacity-reset'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 24),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _opacityPercent == max
                      ? null
                      : () => _setOpacity(max, persist: true),
                  child: Text(
                    t.resetOpacity,
                    style: R9Type.micro.copyWith(
                      fontSize: 11,
                      color: _opacityPercent == max ? ds.faint : ds.primary,
                    ),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                activeTrackColor: ds.primary,
                inactiveTrackColor: ds.line,
                thumbColor: ds.primary,
                overlayColor: ds.primarySoft,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 7,
                  pressedElevation: 0,
                  elevation: 0,
                ),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                tickMarkShape:
                    const RoundSliderTickMarkShape(tickMarkRadius: 0),
              ),
              child: Slider(
                key: const ValueKey('desktop-widget:opacity-slider'),
                min: min.toDouble(),
                max: max.toDouble(),
                divisions: max - min,
                value: _opacityPercent.clamp(min, max).toDouble(),
                label: t.opacityPercent(_opacityPercent),
                onChangeStart: (_) => _draggingOpacity = true,
                onChanged: (value) => _setOpacity(
                  value.round(),
                  persist: !_draggingOpacity,
                ),
                onChangeEnd: (value) {
                  _draggingOpacity = false;
                  _setOpacity(value.round(), persist: true);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickAddField(DsColors ds, R9DesktopWidgetStrings t) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: ds.surface,
              borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
              border: Border.all(color: _addFailed ? ds.danger : ds.line),
            ),
            child: Row(
              children: [
                Icon(Icons.add, size: 15, color: ds.faint),
                const SizedBox(width: 4),
                Expanded(
                  child: TextField(
                    key: const ValueKey('desktop-widget:quick-add'),
                    controller: _quickAdd,
                    focusNode: _quickAddFocus,
                    enabled: !_locked && !_adding,
                    textInputAction: TextInputAction.done,
                    style: R9Type.body.copyWith(fontSize: 13, color: ds.ink),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      hintText: t.quickAddHint,
                      hintStyle: R9Type.body.copyWith(
                        fontSize: 13,
                        color: ds.faint,
                      ),
                    ),
                    onSubmitted: (_) => _submitQuickAdd(),
                  ),
                ),
              ],
            ),
          ),
          if (_addFailed)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 2),
              child: Text(
                t.addFailed,
                style: R9Type.micro.copyWith(color: ds.danger),
              ),
            ),
        ],
      ),
    );
  }

  Widget _body(DsColors ds, R9DesktopWidgetStrings t) {
    if (_locked) return _lockedBody(ds, t);
    final snapshot = _snapshot;
    if (snapshot == null) {
      return Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: ds.faint),
        ),
      );
    }
    if (snapshot.isEmpty) return _emptyBody(ds, t);
    final rows = <Widget>[];
    if (_toggleFailed) {
      rows.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Text(
            t.toggleFailed,
            style: R9Type.micro.copyWith(color: ds.danger),
          ),
        ),
      );
    }
    for (final row in snapshot.today) {
      rows.add(_row(ds, t, row));
    }
    if (snapshot.overdue.isNotEmpty) {
      rows.add(_groupHead(ds, t.overdue, snapshot.overdue.length, ds.warn));
      for (final row in snapshot.overdue) {
        rows.add(_row(ds, t, row));
      }
    }
    if (snapshot.completed.isNotEmpty) {
      rows.add(
        _groupHead(ds, t.completed, snapshot.completed.length, ds.muted),
      );
      for (final row in snapshot.completed) {
        rows.add(_row(ds, t, row));
      }
    }
    return ListView(
      key: const ValueKey('desktop-widget:list'),
      padding: const EdgeInsets.only(bottom: 8),
      children: rows,
    );
  }

  Widget _groupHead(DsColors ds, String label, int count, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Row(
        children: [
          Text(
            label.toUpperCase(),
            style: R9Type.groupLabel.copyWith(fontSize: 11, color: color),
          ),
          const SizedBox(width: 5),
          Text('$count', style: R9Type.micro.copyWith(color: ds.faint)),
        ],
      ),
    );
  }

  Widget _row(DsColors ds, R9DesktopWidgetStrings t, DesktopWidgetRow row) {
    final pending = _pendingKey == row.key;
    final summaryStyle = R9Type.rowTitle.copyWith(
      fontSize: 13.5,
      color: row.completed ? ds.muted : ds.ink,
      decoration: row.completed ? TextDecoration.lineThrough : null,
      decorationColor: ds.faint,
    );
    final meta = <String>[
      if (row.section == DesktopWidgetSection.overdue && row.overdueDays > 0)
        t.overdueDays(row.overdueDays)
      else if (row.dueAt != null && row.dueHasTime)
        r9Clock(row.dueAt!),
      if (row.priority > 0) r9PriorityLabel(row.priority),
    ];
    return InkWell(
      key: ValueKey('desktop-widget:row:${row.key}'),
      onTap: () => _openMain(location: row.deepLink.toString()),
      child: Padding(
        padding: const EdgeInsets.only(left: 4, right: 10),
        child: Row(
          children: [
            Opacity(
              opacity: pending ? 0.5 : 1,
              child: R9Check(
                done: row.completed,
                semanticLabel: row.completed
                    ? t.uncompleteTask(row.summary)
                    : t.completeTask(row.summary),
                onTap: () => _toggle(row),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    row.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: summaryStyle,
                  ),
                  if (meta.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        meta.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: R9Type.micro.copyWith(
                          fontSize: 11,
                          color: row.section == DesktopWidgetSection.overdue
                              ? ds.warn
                              : ds.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (row.priority > 0)
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  color: r9PriorityTone(ds, row.priority),
                  shape: BoxShape.circle,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _emptyBody(DsColors ds, R9DesktopWidgetStrings t) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.task_alt, size: 28, color: ds.faint),
            const SizedBox(height: 8),
            Text(
              t.empty,
              textAlign: TextAlign.center,
              style: R9Type.body.copyWith(color: ds.ink2),
            ),
            const SizedBox(height: 4),
            Text(
              t.emptyHint,
              textAlign: TextAlign.center,
              style: R9Type.micro.copyWith(color: ds.faint),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lockedBody(DsColors ds, R9DesktopWidgetStrings t) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 28, color: ds.faint),
            const SizedBox(height: 8),
            Text(t.locked, style: R9Type.blockTitle.copyWith(color: ds.ink)),
            const SizedBox(height: 4),
            Text(
              t.lockedHint,
              textAlign: TextAlign.center,
              style: R9Type.micro.copyWith(color: ds.muted),
            ),
            const SizedBox(height: 10),
            R9Button(
              key: const ValueKey('desktop-widget:unlock'),
              label: t.openApp,
              variant: R9ButtonVariant.standard,
              small: true,
              onPressed: () => _openMain(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer(DsColors ds, R9DesktopWidgetStrings t) {
    final snapshot = _snapshot;
    final openCount = snapshot == null || _locked
        ? 0
        : snapshot.today.length + snapshot.overdue.length;
    return Container(
      height: 36,
      padding: const EdgeInsets.only(left: 12, right: 26),
      decoration: BoxDecoration(
        color: ds.surface,
        border: Border(top: BorderSide(color: ds.lineSoft)),
      ),
      child: Row(
        children: [
          Expanded(
            child: TextButton(
              key: const ValueKey('desktop-widget:open-main'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 28),
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: ds.ink,
                overlayColor: ds.surface2,
              ),
              onPressed: () => _openMain(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.open_in_new, size: 12, color: ds.muted),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      t.openApp,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.meta.copyWith(
                        fontSize: 11.5,
                        color: ds.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (openCount > 0)
            Text('$openCount', style: R9Type.micro.copyWith(color: ds.faint)),
        ],
      ),
    );
  }
}

/// Assigns the widget engine's UI language before the first frame.
void setDesktopWidgetLocale(Locale locale) {
  R9Locale.code = locale.languageCode;
}

/// Reads the persisted appearance preferences for the widget engine. Pass
/// [prefs] after calling `prefs.reload()` when refreshing from the main engine.
Future<
  ({ThemeMode mode, AppAccent accent, AppThemeStyle style, double textScale})
>
readDesktopWidgetAppearance({SharedPreferences? prefs}) async {
  final store = prefs ?? await SharedPreferences.getInstance();
  final modeName = store.getString(themeModePrefKey);
  final mode = ThemeMode.values.firstWhere(
    (m) => m.name == modeName,
    orElse: () => ThemeMode.system,
  );
  final style = AppThemeStyle.fromId(store.getString('theme_style'));
  final accent = readStoredAccent(store);
  final scale = switch (store.getString('text_scale')) {
    'large' => 1.12,
    'xlarge' => 1.25,
    _ => 1.0,
  };
  return (mode: mode, accent: accent, style: style, textScale: scale);
}
