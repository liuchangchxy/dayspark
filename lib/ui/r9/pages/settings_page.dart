import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../primitives.dart';
import '../state.dart';
import '../tokens.dart';
import 'settings/about_settings.dart';
import 'settings/ai_settings.dart';
import 'settings/appearance_settings.dart';
import 'settings/calendar_settings.dart';
import 'settings/data_settings.dart';
import 'settings/general_settings.dart';
import 'settings/notification_settings.dart';
import 'settings/privacy_settings.dart';
import 'settings/settings_common.dart';
import 'settings/space_settings.dart';
import 'settings/tag_settings.dart';
import 'settings/template_settings.dart';
import 'settings/todo_settings.dart';
import 'settings/trash_settings.dart';
import 'stats_page.dart';
import 'system_calendar_page.dart';

/// Marks AI chosen from Settings' own left column, as opposed to the
/// assistant page's configure sub-page (`'ai'`). The former closes Settings
/// on back/Esc; the latter returns to the assistant.
const String _aiFromSettings = 'ai:primary';

/// R9.1 settings: the prototype's eight-section left column on desktop. On
/// the phone the prototype has no settings index at all — every entry in 我的
/// opens one section's own sub-page (`settings.js settingsMobile()`), so the
/// page shows the active section directly, titled with its name.
/// AI configuration is its own sub-page reached from the assistant page, so
/// the eight stay eight.
class R9SettingsPage extends ConsumerWidget {
  const R9SettingsPage({super.key, this.initialSection});

  /// Entry points outside Settings (e.g. Me → Calendar, or a deep link) open
  /// the overlay directly on a section instead of the first one.
  final R9SettingsSection? initialSection;

  R9SettingsSection _resolveSection(String? name) {
    if (name == _aiFromSettings) return R9SettingsSection.ai;
    for (final section in R9SettingsSection.values) {
      if (section.name == name) return section;
    }
    return initialSection ?? R9SettingsSection.general;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final section = _resolveSection(
      ref.watch(r9WorkspaceProvider.select((state) => state.settingsSection)),
    );
    final desktop = context.r9Desktop;
    // settings.js `settingsView`: the desktop page is the nav column plus the
    // body, with no band of its own — the app's top bar already sits above it,
    // and 返回工作区 closes it from the nav foot. Only the phone has a
    // `.m-sub-top` band, titled with the section's own name.
    if (desktop) return _desktopBody(context, ref, section);
    return Column(
      children: [
        _header(context, ref, section),
        Expanded(child: _mobileBody(ref, section)),
      ],
    );
  }

  void _select(WidgetRef ref, R9SettingsSection section) {
    // Stats and the system calendar are auxiliary pages of their own (the same
    // overlays Me opens), not Settings bodies; selecting them leaves Settings.
    switch (section) {
      case R9SettingsSection.stats:
        ref
            .read(r9WorkspaceProvider.notifier)
            .openOverlay(R9Overlay.stats, pushCurrent: true);
        return;
      case R9SettingsSection.systemCalendar:
        ref
            .read(r9WorkspaceProvider.notifier)
            .openOverlay(R9Overlay.systemCalendar, pushCurrent: true);
        return;
      default:
        break;
    }
    // Selecting AI from the desktop Settings column is a primary-section move,
    // not the assistant page's "configure" sub-page; back/Esc must close
    // Settings instead of jumping to the assistant.
    ref
        .read(r9WorkspaceProvider.notifier)
        .setSettingsSection(
          section == R9SettingsSection.ai ? _aiFromSettings : section.name,
        );
  }

  void _back(BuildContext context, WidgetRef ref, R9SettingsSection section) {
    final notifier = ref.read(r9WorkspaceProvider.notifier);
    if (section == R9SettingsSection.ai &&
        ref.read(r9WorkspaceProvider).settingsSection ==
            R9SettingsSection.ai.name) {
      // AI configuration is reached from the assistant page; its back returns
      // there instead of a settings landing the user never visited.
      notifier.openOverlay(R9Overlay.ai);
      return;
    }
    notifier.closeOverlay();
  }

  Widget _header(
    BuildContext context,
    WidgetRef ref,
    R9SettingsSection section,
  ) {
    final ds = context.r9;
    final s = context.r9s;
    final titleText = Text(
      section.label(s),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: R9Type.rowTitle.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: ds.ink,
      ),
    );
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      // base.css `.m-sub-top`: the phone sub-page title is centred between a
      // 44px back button and a 40px spacer (mobile.js settingsMobile).
      child: Row(
        children: [
          R9IconButton(
            icon: Icons.arrow_back,
            iconSize: 18,
            tooltip: s.back,
            onPressed: () => _back(context, ref, section),
          ),
          Expanded(child: Center(child: titleText)),
          const SizedBox(width: 40),
        ],
      ),
    );
  }

  Widget _desktopBody(
    BuildContext context,
    WidgetRef ref,
    R9SettingsSection section,
  ) {
    final ds = context.r9;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 212, child: _nav(context, ref, section)),
        Container(width: 1, color: ds.line),
        Expanded(
          child: Column(
            children: [
              if (!section.inPrimaryNav) _crumb(context, ref, section),
              Expanded(
                // base.css `.set-inner { max-width: 620px }`: the settings
                // column reads as a compact document, not a full-width table.
                child: Align(
                  alignment: Alignment.topLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 620),
                    child: _sectionBody(ref, section),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _nav(BuildContext context, WidgetRef ref, R9SettingsSection section) {
    final ds = context.r9;
    final s = context.r9s;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 16, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Text(
              s.settingsTitle.toUpperCase(),
              style: R9Type.groupLabel.copyWith(
                fontSize: 11,
                letterSpacing: 1.2,
                color: ds.muted,
              ),
            ),
          ),
          for (final item in R9SettingsSection.values)
            if (item.inPrimaryNav)
              _NavItem(
                section: item,
                selected: section == item,
                onTap: () => _select(ref, item),
              ),
          const Spacer(),
          Container(height: 1, color: ds.lineSoft),
          const SizedBox(height: 10),
          _NavItem(
            label: s.backToWorkspace,
            icon: Icons.arrow_back,
            selected: false,
            onTap: () => ref.read(r9WorkspaceProvider.notifier).closeOverlay(),
          ),
        ],
      ),
    );
  }

  Widget _crumb(
    BuildContext context,
    WidgetRef ref,
    R9SettingsSection section,
  ) {
    final s = context.r9s;
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 10, 30, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: R9Button(
          label: s.back,
          icon: Icons.arrow_back,
          variant: R9ButtonVariant.ghost,
          small: true,
          onPressed: () => _back(context, ref, section),
        ),
      ),
    );
  }

  Widget _mobileBody(WidgetRef ref, R9SettingsSection section) {
    // The phone's `.m-sub-top` header already carries the only back entry;
    // a second breadcrumb here duplicated it.
    return _sectionBody(ref, section);
  }

  Widget _sectionBody(WidgetRef ref, R9SettingsSection section) {
    switch (section) {
      case R9SettingsSection.general:
        return const R9GeneralSettings();
      case R9SettingsSection.appearance:
        return const R9AppearanceSettings();
      case R9SettingsSection.todo:
        return const R9TodoSettings();
      case R9SettingsSection.calendar:
        return const R9CalendarSettings();
      case R9SettingsSection.tags:
        return const R9TagSettings();
      case R9SettingsSection.spaces:
        return const R9SpaceSettings();
      case R9SettingsSection.templates:
        return const R9TemplateSettingsPage();
      case R9SettingsSection.data:
        return const R9DataSettings();
      case R9SettingsSection.notifications:
        return const R9NotificationSettings();
      case R9SettingsSection.privacy:
        return const R9PrivacySettings();
      case R9SettingsSection.trash:
        return const R9TrashSettings();
      case R9SettingsSection.about:
        return const R9AboutSettings();
      case R9SettingsSection.stats:
        return const R9StatsPage();
      case R9SettingsSection.systemCalendar:
        return const R9SystemCalendarPage();
      case R9SettingsSection.ai:
        return const R9AiSettings();
    }
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    this.section,
    required this.selected,
    required this.onTap,
    this.icon,
    this.label,
  });

  final R9SettingsSection? section;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = context.r9s;
    final resolvedIcon = icon ?? section!.icon;
    return Material(
      color: selected ? ds.navActive : Colors.transparent,
      borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
        child: Container(
          height: 38,
          margin: const EdgeInsets.only(bottom: 1),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Row(
            children: [
              Icon(
                resolvedIcon,
                size: 14,
                color: selected ? ds.primary : ds.faint,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label ?? section!.label(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: R9Type.meta.copyWith(
                    fontSize: 12.5,
                    color: selected ? ds.ink : ds.ink2,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
