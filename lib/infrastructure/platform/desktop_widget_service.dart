import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'desktop_widget_service_contract.dart';
import 'desktop_widget_service_stub.dart'
    if (dart.library.io) 'desktop_widget_service_windows.dart' as impl;

export 'desktop_widget_service_contract.dart';

/// Creates the main-engine desktop widget host service. Windows gets the real
/// native floating window bridge; every other platform (and web) is a no-op.
DesktopWidgetHostService createDesktopWidgetHostService() =>
    impl.createDesktopWidgetHostService();

final desktopWidgetHostServiceProvider = Provider<DesktopWidgetHostService>(
  (ref) => createDesktopWidgetHostService(),
);
