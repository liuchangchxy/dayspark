import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/providers/privacy_lock_provider.dart';
import '../../infrastructure/platform/desktop_shell_service.dart';
import 'composer_draft.dart';
import 'format.dart';
import 'state.dart';

/// R12 §6.8 desktop L0 capture mode. `true` while the compact always-on-top
/// window owns the shell and only [R9CaptureSurface] is rendered.
final r9DesktopCaptureModeProvider =
    NotifierProvider<R9DesktopCaptureModeNotifier, bool>(
      R9DesktopCaptureModeNotifier.new,
    );

class R9DesktopCaptureModeNotifier extends Notifier<bool> {
  Future<void>? _pending;
  DesktopCaptureWindowState? _savedWindow;
  bool _disposed = false;
  bool _dismissedByBlur = false;

  @override
  bool build() {
    ref.onDispose(() => _disposed = true);
    // Any way out of L0 — submit, cancel, Esc, upgrade or continue draft —
    // ends compact mode and restores the main window.
    ref.listen<bool>(r9ComposerOpenProvider, (_, __) => _syncIfCaptureEnded());
    ref.listen<R9ComposerDraft?>(
      r9ComposerProvider,
      (_, __) => _syncIfCaptureEnded(),
    );
    return false;
  }

  /// Hotkey / tray entry. Waits for the privacy lock instead of bypassing it.
  Future<void> requestCapture() {
    if (state) return Future.value();
    return _pending ??= _requestCapture().whenComplete(() {
      _pending = null;
    });
  }

  Future<void> _requestCapture() async {
    final shell = ref.read(desktopShellServiceProvider);
    final lockNotifier = ref.read(privacyLockProvider.notifier);
    await lockNotifier.initialize(applySurfaces: false);
    var originHidden = false;
    final lock = ref.read(privacyLockProvider);
    if (lock.enabled && lock.locked) {
      // A hidden tray window must reveal the lock screen so the user can
      // unlock; remember it was hidden so capture returns to the tray.
      final visible = await shell.isMainWindowVisible();
      if (!visible) {
        originHidden = true;
        await shell.showMainWindow();
      }
    }
    await lockNotifier.waitUntilUnlocked();
    if (_disposed || state) return;
    final snapshot = await shell.enterCaptureMode();
    final previous = originHidden
        ? snapshot.copyWith(visible: false)
        : snapshot;
    if (_disposed) {
      await shell.exitCaptureMode(previous);
      return;
    }
    _savedWindow = previous;
    _openCaptureDraft();
    state = true;
  }

  void _openCaptureDraft() {
    final now = DateTime.now();
    final today = r9Day(now);
    ref
        .read(r9ComposerProvider.notifier)
        .open(
          R9ComposerSeed(
            kind: R9ComposerKind.todo,
            origin: R9ComposerOrigin.today,
            date: today,
            capture: true,
            captureDate: today,
            due: today,
          ),
          now: now,
        );
    ref.read(r9ComposerOpenProvider.notifier).state = true;
    ref.read(r9WorkspaceProvider.notifier).closeOverlay();
  }

  /// The compact window lost focus (user clicked another app). Behaves like
  /// Esc — a resumed live draft survives, an untouched capture draft is
  /// discarded — and restores the main window without stealing focus back.
  void dismissByBlur() {
    if (!state) return;
    _dismissedByBlur = true;
    cancelR9CaptureWith(ref.read);
    // The composer listeners normally end capture mode synchronously; guard
    // in case the draft was already gone and nothing changed.
    if (state) _endCaptureMode();
  }

  void _syncIfCaptureEnded() {
    if (!state) return;
    final open = ref.read(r9ComposerOpenProvider);
    final draft = ref.read(r9ComposerProvider);
    if (open && draft != null && draft.capture) return;
    _endCaptureMode();
  }

  void _endCaptureMode() {
    state = false;
    final restoreFocus = !_dismissedByBlur;
    _dismissedByBlur = false;
    final previous = _savedWindow;
    _savedWindow = null;
    if (previous == null) return;
    final shell = ref.read(desktopShellServiceProvider);
    unawaited(() async {
      try {
        await shell.exitCaptureMode(previous, restoreFocus: restoreFocus);
      } catch (error) {
        debugPrint('desktop capture: restore window failed: $error');
      }
    }());
  }
}
