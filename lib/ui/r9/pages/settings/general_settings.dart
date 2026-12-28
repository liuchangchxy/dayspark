import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../domain/providers/locale_provider.dart';
import '../../../../domain/providers/onboarding_provider.dart';
import '../../primitives.dart';
import '../../state.dart';
import 'desktop_widget_settings.dart';
import 'settings_common.dart';
import 'shortcuts_settings.dart';

/// Settings · 通用. Interface language, start page and navigation order.
///
/// Language affects every string and the start page affects launch routing,
/// so neither is a visual appearance choice; both moved here from Appearance
/// (feedback audit F-11). The start-page choices are the four workspace views
/// in the user's dragged dock order (F-09): the desktop top bar and mobile
/// dock share `R9Workspace.dockOrder`, and "Me" is selectable too.
class R9GeneralSettings extends ConsumerWidget {
  const R9GeneralSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.r9s;
    final locale = ref.watch(localeProvider);
    final workspace = ref.watch(r9WorkspaceProvider);
    final languageTag = locale == null
        ? 'system'
        : (locale.languageCode == 'zh' ? 'zh' : 'en');
    String viewLabel(R9View view) => switch (view) {
      R9View.today => s.startupToday,
      R9View.todo => s.startupTodo,
      R9View.calendar => s.startupCalendar,
      R9View.me => s.startupMe,
    };

    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.sectionGeneral, intro: s.generalIntro),
        R9SectionHead(label: s.languageSection),
        R9QuickRow<String>(
          value: languageTag,
          onChanged: (tag) {
            final notifier = ref.read(localeProvider.notifier);
            switch (tag) {
              case 'zh':
                notifier.setLocale(const Locale('zh'));
              case 'en':
                notifier.setLocale(const Locale('en'));
              default:
                notifier.setLocale(null);
            }
          },
          options: [
            ('system', s.languageSystem),
            ('zh', s.languageZh),
            ('en', s.languageEn),
          ],
        ),
        R9SettingsNote(s.languageNote),
        R9SectionHead(label: s.startupSection),
        R9QuickRow<R9View>(
          value: workspace.startView,
          onChanged: (view) =>
              ref.read(r9WorkspaceProvider.notifier).setStartView(view),
          options: [
            for (final view in workspace.dockOrder) (view, viewLabel(view)),
          ],
        ),
        R9SettingsNote(s.startupNote),
        R9SectionHead(label: s.navOrderSection),
        R9SettingsNote(s.startupDragNote),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            key: const ValueKey('settings:reset-nav-order'),
            label: s.resetNavOrder,
            variant: R9ButtonVariant.ghost,
            small: true,
            onPressed: () {
              ref.read(r9WorkspaceProvider.notifier).resetDockOrder();
              r9Toast(context, s.navOrderReset);
            },
          ),
        ),
        R9SectionHead(label: s.onboardingSection),
        R9SettingsNote(s.onboardingNote),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: R9Button(
            key: const ValueKey('settings:replay-onboarding'),
            label: s.replayOnboarding,
            variant: R9ButtonVariant.standard,
            small: true,
            onPressed: () {
              // Close Settings first so the guide sits over the workspace.
              ref.read(r9WorkspaceProvider.notifier).closeOverlay();
              ref.read(onboardingSeenProvider.notifier).replay();
            },
          ),
        ),
        const R9ShortcutSettingsEntry(),
        const R9DesktopWidgetSettingsEntry(),
      ],
    );
  }
}
