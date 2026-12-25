import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:dayspark/core/security/pin_hasher.dart';
import 'package:dayspark/domain/providers/privacy_lock_provider.dart';
import 'package:dayspark/l10n/r9_privacy_strings.dart';

/// Full-screen unlock surface: PIN keypad plus a biometric button that only
/// appears when biometrics are available and enabled.
class PrivacyLockScreen extends ConsumerStatefulWidget {
  const PrivacyLockScreen({super.key});

  @override
  ConsumerState<PrivacyLockScreen> createState() => _PrivacyLockScreenState();
}

class _PrivacyLockScreenState extends ConsumerState<PrivacyLockScreen> {
  String _pin = '';
  bool _submitting = false;

  Future<void> _submit() async {
    if (_submitting || _pin.length < kPinMinLength) return;
    setState(() => _submitting = true);
    final candidate = _pin;
    final ok = await ref
        .read(privacyLockProvider.notifier)
        .unlockWithPin(candidate);
    if (!mounted) return;
    setState(() {
      _submitting = false;
      if (!ok) _pin = '';
    });
  }

  Future<void> _biometric() async {
    if (_submitting || ref.read(privacyLockProvider).authenticating) return;
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    setState(() => _submitting = true);
    final ok = await ref
        .read(privacyLockProvider.notifier)
        .unlockWithBiometric(reason: s.biometricReason);
    if (!mounted) return;
    setState(() {
      _submitting = false;
      if (!ok) _pin = '';
    });
  }

  void _append(String digit) {
    if (_submitting) return;
    if (_pin.length >= kPinMaxLength) return;
    setState(() {
      _pin += digit;
      ref.read(privacyLockProvider.notifier).clearError();
    });
  }

  void _delete() {
    if (_submitting) return;
    if (_pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      ref.read(privacyLockProvider.notifier).clearError();
    });
  }

  String? _errorCopy(PrivacyLockState state, R9PrivacyStrings s) {
    return switch (state.error) {
      PrivacyLockError.wrongPin => s.wrongPin,
      PrivacyLockError.invalidPin => s.pinFormatError,
      PrivacyLockError.biometricFailed => s.biometricFailed,
      PrivacyLockError.biometricUnavailable => s.biometricUnavailable,
      null => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(privacyLockProvider);
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canSubmit =
        _pin.length >= kPinMinLength && !_submitting && !state.authenticating;
    final showBiometric = state.biometricEnabled && state.biometricAvailable;
    final errorText = _errorCopy(state, s);
    return Listener(
      behavior: HitTestBehavior.opaque,
      child: Material(
        color: scheme.surface,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 20,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: scheme.primaryContainer,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.lock_outline,
                                color: scheme.onPrimaryContainer,
                                size: 30,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              s.lockScreenTitle,
                              textAlign: TextAlign.center,
                              style: textTheme.titleLarge?.copyWith(
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              s.lockScreenHint,
                              textAlign: TextAlign.center,
                              style: textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 20),
                            Semantics(
                              label: s.pinLabel,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(kPinMaxLength, (index) {
                                  final filled = index < _pin.length;
                                  return Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: filled
                                          ? scheme.primary
                                          : Colors.transparent,
                                      border: Border.all(
                                        color: filled
                                            ? scheme.primary
                                            : scheme.outlineVariant,
                                        width: 1.5,
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              height: 22,
                              child: errorText == null
                                  ? null
                                  : Text(
                                      errorText,
                                      key: const ValueKey('privacy:error'),
                                      textAlign: TextAlign.center,
                                      style: textTheme.bodySmall?.copyWith(
                                        color: scheme.error,
                                      ),
                                    ),
                            ),
                            const SizedBox(height: 8),
                            _Keypad(
                              enabled: !_submitting && !state.authenticating,
                              showBiometric: showBiometric,
                              authenticating: state.authenticating,
                              onDigit: _append,
                              onDelete: _delete,
                              onBiometric: _biometric,
                              deleteLabel: s.pinDelete,
                              biometricLabel: s.biometricUnlock,
                              scheme: scheme,
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              height: 48,
                              child: FilledButton(
                                key: const ValueKey('privacy:unlock'),
                                onPressed: canSubmit ? _submit : null,
                                child: Text(s.pinEnter),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  const _Keypad({
    required this.enabled,
    required this.showBiometric,
    required this.authenticating,
    required this.onDigit,
    required this.onDelete,
    required this.onBiometric,
    required this.deleteLabel,
    required this.biometricLabel,
    required this.scheme,
  });

  final bool enabled;
  final bool showBiometric;
  final bool authenticating;
  final ValueChanged<String> onDigit;
  final VoidCallback onDelete;
  final VoidCallback onBiometric;
  final String deleteLabel;
  final String biometricLabel;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    Widget digitKey(int digit) {
      return _KeyButton(
        key: ValueKey('privacy:digit-$digit'),
        label: '$digit',
        onTap: enabled ? () => onDigit('$digit') : null,
        scheme: scheme,
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(child: digitKey(1)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(2)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(3)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: digitKey(4)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(5)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(6)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: digitKey(7)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(8)),
            const SizedBox(width: 12),
            Expanded(child: digitKey(9)),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: showBiometric
                  ? _KeyButton(
                      key: const ValueKey('privacy:biometric'),
                      icon: Icons.fingerprint,
                      semanticsLabel: biometricLabel,
                      busy: authenticating,
                      onTap: enabled ? onBiometric : null,
                      scheme: scheme,
                    )
                  : const SizedBox.shrink(),
            ),
            const SizedBox(width: 12),
            Expanded(child: digitKey(0)),
            const SizedBox(width: 12),
            Expanded(
              child: _KeyButton(
                key: const ValueKey('privacy:delete'),
                icon: Icons.backspace_outlined,
                semanticsLabel: deleteLabel,
                onTap: enabled ? onDelete : null,
                scheme: scheme,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _KeyButton extends StatelessWidget {
  const _KeyButton({
    super.key,
    this.label,
    this.icon,
    this.semanticsLabel,
    this.busy = false,
    required this.onTap,
    required this.scheme,
  });

  final String? label;
  final IconData? icon;
  final String? semanticsLabel;
  final bool busy;
  final VoidCallback? onTap;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final child = busy
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.primary,
            ),
          )
        : icon != null
        ? Icon(
            icon,
            color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
          )
        : Text(
            label ?? '',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
              fontWeight: FontWeight.w500,
            ),
          );
    final button = SizedBox(
      height: 56,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Center(child: child),
        ),
      ),
    );
    if (semanticsLabel != null) {
      return Semantics(
        button: true,
        enabled: enabled,
        label: semanticsLabel,
        child: button,
      );
    }
    return button;
  }
}
