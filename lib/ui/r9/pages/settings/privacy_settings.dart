import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/security/pin_hasher.dart';
import '../../../../domain/providers/privacy_lock_provider.dart';
import '../../../../l10n/r9_privacy_strings.dart';
import '../../../../l10n/r9_settings_strings.dart';
import '../../tokens.dart';
import 'settings_common.dart';

/// Settings · 隐私与安全 → 应用隐私锁 (R12 #5).
///
/// Enable (set PIN + confirm + optional biometrics), toggle biometrics,
/// change PIN (verifies current PIN), and disable (verifies PIN then clears).
class R9PrivacySettings extends ConsumerStatefulWidget {
  const R9PrivacySettings({super.key});

  @override
  ConsumerState<R9PrivacySettings> createState() => _R9PrivacySettingsState();
}

class _R9PrivacySettingsState extends ConsumerState<R9PrivacySettings> {
  bool _busy = false;

  Future<void> _enable() async {
    if (_busy) return;
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final pin = await _askSetPin(context);
    if (pin == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final notifier = ref.read(privacyLockProvider.notifier);
      final ok = await notifier.enable(pin: pin);
      if (!mounted) return;
      if (!ok) {
        _showError(s);
        return;
      }
      final available =
          ref.read(biometricAvailableProvider).valueOrNull ??
          ref.read(privacyLockProvider).biometricAvailable;
      if (available && mounted) {
        final enableBio = await r9Confirm(
          context,
          title: s.enableBiometricTitle,
          body: s.enableBiometricBody,
          confirmLabel: s.enable,
          cancelLabel: s.notNow,
        );
        if (enableBio && mounted) {
          await notifier.setBiometricEnabled(true);
        }
      }
      if (mounted) r9Toast(context, s.privacyEnabled);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disable() async {
    if (_busy) return;
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final pin = await _askVerifyPin(context);
    if (pin == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final ok = await ref.read(privacyLockProvider.notifier).disable(pin: pin);
      if (!mounted) return;
      if (!ok) {
        _showError(s);
        return;
      }
      r9Toast(context, s.privacyDisabled);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePin() async {
    if (_busy) return;
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final input = await _askChangePin(context);
    if (input == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final ok = await ref
          .read(privacyLockProvider.notifier)
          .changePin(currentPin: input.currentPin, newPin: input.newPin);
      if (!mounted) return;
      if (!ok) {
        _showError(s);
        return;
      }
      r9Toast(context, s.pinChanged);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleBiometric(bool value) async {
    if (_busy) return;
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    setState(() => _busy = true);
    try {
      final ok = await ref
          .read(privacyLockProvider.notifier)
          .setBiometricEnabled(value);
      if (!mounted) return;
      if (!ok) {
        _showError(s);
        return;
      }
      r9Toast(
        context,
        value ? s.biometricEnabledToast : s.biometricDisabledToast,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Desktop windows have no background pause cycle, so an enabled lock
  /// needs an explicit way to lock immediately.
  Future<void> _lockNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(privacyLockProvider.notifier).lock();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(R9PrivacyStrings s) {
    final error = ref.read(privacyLockProvider).error;
    final message = switch (error) {
      PrivacyLockError.wrongPin => s.wrongPin,
      PrivacyLockError.invalidPin => s.pinFormatError,
      PrivacyLockError.biometricFailed => s.biometricFailed,
      PrivacyLockError.biometricUnavailable => s.biometricUnavailable,
      null => s.wrongPin,
    };
    r9Toast(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final lock = ref.watch(privacyLockProvider);
    final bioAvailable =
        ref.watch(biometricAvailableProvider).valueOrNull ??
        lock.biometricAvailable;
    // Same desktop triple the lock provider uses for its lifecycle handling.
    final desktop =
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.linux;
    return R9SettingsScroll(
      children: [
        R9SettingsHeader(title: s.privacyTitle, intro: s.privacyIntro),
        const SizedBox(height: 14),
        R9SettingsCard(
          children: [
            R9SettingsToggleRow(
              key: const ValueKey('privacy:lock-toggle'),
              label: s.privacyLockToggle,
              description: s.privacyLockToggleDesc,
              value: lock.enabled,
              onChanged: _busy
                  ? null
                  : (value) => value ? _enable() : _disable(),
              divider: lock.enabled,
            ),
            if (lock.enabled) ...[
              R9SettingsToggleRow(
                key: const ValueKey('privacy:biometric-toggle'),
                label: s.biometricToggle,
                description: bioAvailable
                    ? s.biometricToggleDesc
                    : s.biometricUnsupported,
                value: lock.biometricEnabled && bioAvailable,
                onChanged: (_busy || !bioAvailable) ? null : _toggleBiometric,
              ),
              _PrivacyActionRow(
                key: const ValueKey('privacy:change-pin'),
                label: s.changePin,
                description: s.changePinDesc,
                enabled: !_busy,
                onTap: _changePin,
              ),
              if (desktop && !lock.locked)
                _PrivacyActionRow(
                  key: const ValueKey('privacy:lock-now'),
                  label: s.lockNow,
                  description: s.lockNowDesc,
                  enabled: !_busy,
                  onTap: _lockNow,
                ),
              _PrivacyActionRow(
                key: const ValueKey('privacy:disable-lock'),
                label: s.disableLock,
                description: s.disableLockDesc,
                enabled: !_busy,
                danger: true,
                onTap: _disable,
                divider: false,
              ),
            ],
          ],
        ),
        R9SettingsNote(s.privacyNote),
      ],
    );
  }
}

class _PrivacyActionRow extends StatelessWidget {
  const _PrivacyActionRow({
    super.key,
    required this.label,
    required this.description,
    required this.enabled,
    required this.onTap,
    this.danger = false,
    this.divider = true,
  });

  final String label;
  final String description;
  final bool enabled;
  final VoidCallback onTap;
  final bool danger;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          decoration: BoxDecoration(
            border: divider
                ? Border(bottom: BorderSide(color: ds.lineSoft))
                : null,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: R9Type.fieldLabel.copyWith(
                        fontSize: 13,
                        color: enabled
                            ? (danger ? ds.danger : ds.ink)
                            : ds.faint,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: R9Type.meta.copyWith(color: ds.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.chevron_right,
                size: 18,
                color: enabled ? ds.muted : ds.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _PinDialogMode { setPin, verify, changePin }

class _PinChange {
  const _PinChange(this.currentPin, this.newPin);

  final String currentPin;
  final String newPin;
}

Future<String?> _askSetPin(BuildContext context) {
  return showDialog<String>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (_) => const _PinDialog(mode: _PinDialogMode.setPin),
  );
}

Future<String?> _askVerifyPin(BuildContext context) {
  return showDialog<String>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (_) => const _PinDialog(mode: _PinDialogMode.verify),
  );
}

Future<_PinChange?> _askChangePin(BuildContext context) {
  return showDialog<_PinChange>(
    context: context,
    animationStyle: R9Motion.dialogStyle(context),
    builder: (_) => const _PinDialog(mode: _PinDialogMode.changePin),
  );
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.mode});

  final _PinDialogMode mode;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit(R9PrivacyStrings s) {
    switch (widget.mode) {
      case _PinDialogMode.verify:
        final pin = _current.text;
        if (!isValidPin(pin)) {
          setState(() => _error = s.pinFormatError);
          return;
        }
        Navigator.of(context).pop(pin);
      case _PinDialogMode.setPin:
        final pin = _next.text;
        if (!isValidPin(pin)) {
          setState(() => _error = s.pinFormatError);
          return;
        }
        if (_confirm.text != pin) {
          setState(() => _error = s.pinMismatchError);
          return;
        }
        Navigator.of(context).pop(pin);
      case _PinDialogMode.changePin:
        final current = _current.text;
        final next = _next.text;
        if (!isValidPin(current) || !isValidPin(next)) {
          setState(() => _error = s.pinFormatError);
          return;
        }
        if (_confirm.text != next) {
          setState(() => _error = s.pinMismatchError);
          return;
        }
        if (current == next) {
          // A new PIN equal to the current one changes nothing; say so
          // instead of reusing the "PINs do not match" message, which would
          // point at the wrong field.
          setState(() => _error = s.pinSameAsCurrent);
          return;
        }
        Navigator.of(context).pop(_PinChange(current, next));
    }
  }

  Widget _field({
    required Key key,
    required String label,
    required TextEditingController controller,
  }) {
    final ds = context.r9;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: R9Type.fieldLabel.copyWith(color: ds.muted)),
          const SizedBox(height: 5),
          TextField(
            key: key,
            controller: controller,
            obscureText: true,
            keyboardType: TextInputType.number,
            autofocus:
                key == const ValueKey('privacy:pin-new') ||
                key == const ValueKey('privacy:pin-old') ||
                key == const ValueKey('privacy:pin-current'),
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(kPinMaxLength),
            ],
            style: R9Type.fieldValue.copyWith(fontSize: 13.5, color: ds.ink),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) =>
                _submit(R9PrivacyStrings(Localizations.localeOf(context))),
            decoration: InputDecoration(
              filled: true,
              fillColor: ds.surface,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 11,
                vertical: 12,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                borderSide: BorderSide(color: ds.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ds.r(R9Size.r3)),
                borderSide: BorderSide(color: ds.primary, width: 1.4),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = R9PrivacyStrings(Localizations.localeOf(context));
    final ss = R9SettingsStrings(Localizations.localeOf(context));
    final ds = context.r9;
    final title = switch (widget.mode) {
      _PinDialogMode.setPin => s.setPinTitle,
      _PinDialogMode.verify => s.verifyPinTitle,
      _PinDialogMode.changePin => s.changePin,
    };
    final confirmLabel = widget.mode == _PinDialogMode.verify
        ? s.verify
        : ss.save;
    return Dialog(
      backgroundColor: ds.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ds.r(R9Size.r6)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: R9Type.sectionTitle.copyWith(color: ds.ink)),
              if (widget.mode == _PinDialogMode.setPin) ...[
                const SizedBox(height: 4),
                Text(
                  s.setPinSubtitle,
                  style: R9Type.meta.copyWith(color: ds.muted),
                ),
              ],
              const SizedBox(height: 12),
              if (widget.mode == _PinDialogMode.verify)
                _field(
                  key: const ValueKey('privacy:pin-current'),
                  label: s.pinCurrentLabel,
                  controller: _current,
                )
              else if (widget.mode == _PinDialogMode.changePin) ...[
                _field(
                  key: const ValueKey('privacy:pin-old'),
                  label: s.pinCurrentLabel,
                  controller: _current,
                ),
                _field(
                  key: const ValueKey('privacy:pin-new'),
                  label: s.pinNewLabel,
                  controller: _next,
                ),
                _field(
                  key: const ValueKey('privacy:pin-confirm'),
                  label: s.pinConfirmLabel,
                  controller: _confirm,
                ),
              ] else ...[
                _field(
                  key: const ValueKey('privacy:pin-new'),
                  label: s.pinNewLabel,
                  controller: _next,
                ),
                _field(
                  key: const ValueKey('privacy:pin-confirm'),
                  label: s.pinConfirmLabel,
                  controller: _confirm,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 2),
                Text(
                  _error!,
                  key: const ValueKey('privacy:pin-dialog-error'),
                  style: R9Type.meta.copyWith(color: ds.danger),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const ValueKey('privacy:pin-cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      ss.cancel,
                      style: R9Type.fieldLabel.copyWith(color: ds.muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const ValueKey('privacy:pin-confirm-submit'),
                    onPressed: () => _submit(s),
                    child: Text(confirmLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
