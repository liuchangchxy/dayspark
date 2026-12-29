import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/l10n/r9_privacy_strings.dart';
import 'package:dayspark/ui/r9/privacy/privacy_lock_screen.dart';

/// Wraps the main UI with the privacy lock:
/// - before initialization: an opaque startup cover (no content visible);
/// - when locked: an opaque, interactive lock screen that blocks all pointer,
///   focus, semantics and ticker activity underneath;
/// - while `inactive` / `hidden`: an app-switcher cover so recent-task
///   snapshots never show app content.
class PrivacyLockGate extends ConsumerStatefulWidget {
  const PrivacyLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PrivacyLockGate> createState() => _PrivacyLockGateState();
}

class _PrivacyLockGateState extends ConsumerState<PrivacyLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(ref.read(privacyLockProvider.notifier).initialize());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    unawaited(ref.read(privacyLockProvider.notifier).onLifecycleChanged(state));
  }

  @override
  Widget build(BuildContext context) {
    final lock = ref.watch(privacyLockProvider);
    final showCover = lock.enabled && lock.showAppSwitcherCover;
    final blocked = !lock.initialized || lock.locked || showCover;
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        TickerMode(
          enabled: !blocked,
          child: ExcludeFocus(
            excluding: blocked,
            child: AbsorbPointer(
              absorbing: blocked,
              child: ExcludeSemantics(excluding: blocked, child: widget.child),
            ),
          ),
        ),
        if (!lock.initialized)
          Positioned.fill(
            key: const ValueKey('privacy:startup-cover'),
            child: ColoredBox(
              color: scheme.surface,
              child: Center(
                child: Icon(
                  Icons.lock_outline,
                  color: scheme.primary,
                  size: 40,
                ),
              ),
            ),
          ),
        if (lock.initialized && lock.locked && !showCover)
          Positioned.fill(
            child: PrivacyLockScreen(
              key: const ValueKey('privacy:lock-screen'),
            ),
          ),
        if (lock.initialized && showCover)
          Positioned.fill(
            child: PrivacyAppSwitcherCover(
              key: const ValueKey('privacy:app-switcher-cover'),
            ),
          ),
      ],
    );
  }
}

/// Opaque recent-tasks cover shown while the app is inactive.
class PrivacyAppSwitcherCover extends StatelessWidget {
  const PrivacyAppSwitcherCover({super.key});

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final s = R9PrivacyStrings(locale);
    final scheme = Theme.of(context).colorScheme;
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: Material(
        color: scheme.surface,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lock_outline, size: 44, color: scheme.primary),
              const SizedBox(height: 16),
              Text(
                s.appSwitcherTitle,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                s.appSwitcherHint,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
