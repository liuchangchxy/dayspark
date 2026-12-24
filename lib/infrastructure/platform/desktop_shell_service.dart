import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop_shell_service_contract.dart';
import 'desktop_shell_service_stub.dart'
    if (dart.library.io) 'desktop_shell_service_windows.dart' as impl;

export 'desktop_shell_service_contract.dart';

/// Creates the platform shell service. Windows gets the real tray/hotkey
/// integration; every other platform (and web) is a safe no-op.
DesktopShellService createDesktopShellService() =>
    impl.createDesktopShellService();

final desktopShellServiceProvider = Provider<DesktopShellService>(
  (ref) => createDesktopShellService(),
);
