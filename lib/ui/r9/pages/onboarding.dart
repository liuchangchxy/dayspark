import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/providers/onboarding_provider.dart';
import '../../../l10n/r9_onboarding_strings.dart';
import '../primitives.dart';
import '../tokens.dart';

/// R12 B3.5 first-run onboarding: three lightweight pages shown once over the
/// shell. It never asks for a permission and can be skipped at any time; the
/// preference is written when the guide is finished or skipped. Settings can
/// replay it through [OnboardingSeenNotifier.replay].
class R9OnboardingOverlay extends ConsumerStatefulWidget {
  const R9OnboardingOverlay({super.key});

  @override
  ConsumerState<R9OnboardingOverlay> createState() =>
      _R9OnboardingOverlayState();
}

class _R9OnboardingOverlayState extends ConsumerState<R9OnboardingOverlay> {
  final _pages = PageController();
  int _index = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _next() {
    if (_index >= 2) {
      _finish();
      return;
    }
    _pages.nextPage(
      duration: R9Motion.of(context, R9Motion.page),
      curve: R9Motion.enter,
    );
  }

  void _finish() {
    ref.read(onboardingSeenProvider.notifier).markSeen();
  }

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final s = R9OnboardingStrings(Localizations.localeOf(context));
    final desktop = context.r9Desktop;
    final pages = <_OnboardingPage>[
      _OnboardingPage(
        icon: Icons.wb_sunny_outlined,
        title: s.todayTitle,
        body: s.todayBody,
      ),
      _OnboardingPage(
        icon: Icons.add_circle_outline,
        title: s.createTitle,
        body: s.createBody,
      ),
      _OnboardingPage(
        icon: Icons.shield_outlined,
        title: s.syncTitle,
        body: s.syncBody,
      ),
    ];
    final isLast = _index == pages.length - 1;
    final card = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: Container(
        key: const ValueKey('onboarding:card'),
        padding: EdgeInsets.all(desktop ? 28 : 22),
        decoration: BoxDecoration(
          color: ds.surface,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r7)),
          border: Border.all(color: ds.line),
          boxShadow: R9Shadows.two(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    s.pageCount(_index, pages.length),
                    style: R9Type.micro.copyWith(color: ds.muted),
                  ),
                ),
                TextButton(
                  key: const ValueKey('onboarding:skip'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: ds.muted,
                  ),
                  onPressed: _finish,
                  child: Text(
                    s.skip,
                    style: R9Type.meta.copyWith(color: ds.muted),
                  ),
                ),
              ],
            ),
            SizedBox(
              height: desktop ? 220 : 236,
              child: PageView(
                controller: _pages,
                onPageChanged: (index) => setState(() => _index = index),
                children: [
                  for (final page in pages)
                    _OnboardingPageView(page: page, compact: !desktop),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < pages.length; i++)
                  AnimatedContainer(
                    duration: R9Motion.of(context, R9Motion.fast),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _index ? 18 : 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: i == _index ? ds.primary : ds.line,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: R9Button(
                key: const ValueKey('onboarding:next'),
                label: isLast ? s.start : s.next,
                variant: R9ButtonVariant.primary,
                onPressed: _next,
              ),
            ),
          ],
        ),
      ),
    );
    return Positioned.fill(
      key: const ValueKey('onboarding:overlay'),
      child: Material(
        color: ds.scrim,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: card,
            ),
          ),
        ),
      ),
    );
  }
}

class _OnboardingPage {
  const _OnboardingPage({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;
}

class _OnboardingPageView extends StatelessWidget {
  const _OnboardingPageView({required this.page, required this.compact});

  final _OnboardingPage page;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: ds.primarySoft,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(page.icon, size: 28, color: ds.primary),
        ),
        const SizedBox(height: 16),
        Text(
          page.title,
          textAlign: TextAlign.center,
          style: R9Type.sheetTitle.copyWith(
            fontSize: compact ? 19 : 21,
            color: ds.ink,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          page.body,
          textAlign: TextAlign.center,
          style: R9Type.body.copyWith(
            fontSize: 13.5,
            height: 1.65,
            color: ds.muted,
          ),
        ),
      ],
    );
  }
}
