import 'dart:async';
import 'dart:ui' show AppExitResponse, AppLifecycleState, Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:home_widget/home_widget.dart';

import 'l10n/app_localizations.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/platform_target.dart';
import 'core/utils/platform_scroll_behavior.dart';
import 'domain/mcp/local_mcp_service.dart';
import 'domain/providers/home_widget_provider.dart';
import 'domain/providers/database_provider.dart';
import 'domain/providers/background_sync_provider.dart';
import 'domain/providers/record_bus_provider.dart';
import 'domain/providers/system_calendar_provider.dart';
import 'domain/providers/sync_client_provider.dart'
    show deviceRegistrationProvider, syncRuntimeProvider;
import 'domain/providers/trash_retention_provider.dart';
import 'domain/providers/theme_provider.dart'
    show
        themeModeProvider,
        themeStyleProvider,
        themeColorProvider,
        textScaleOptionProvider;
import 'domain/providers/locale_provider.dart';
import 'domain/providers/privacy_lock_provider.dart';
import 'infrastructure/platform/alarm_service.dart';
import 'infrastructure/platform/desktop_shell_service.dart';
import 'infrastructure/platform/desktop_shell_service_windows.dart'
    show WindowsDesktopShellService;
import 'infrastructure/platform/home_widget_interactivity.dart';
import 'infrastructure/platform/notification_service.dart';
import 'ui/r9/desktop_capture.dart';
import 'ui/r9/desktop_widget/desktop_widget_entry.dart'
    show runDesktopWidgetEntry;
import 'ui/r9/desktop_widget/desktop_widget_runtime.dart'
    show desktopWidgetRuntimeProvider;
import 'ui/r9/privacy/privacy_lock_gate.dart';

/// Entrypoint for the Windows floating desktop widget's own Flutter engine
/// (see windows/runner/desktop_widget_window.cpp). It must live in the same
/// Dart library as [main] and carry `@pragma('vm:entry-point')` so AOT keeps
/// it.
@pragma('vm:entry-point')
Future<void> desktopWidgetMain(List<String> args) => runDesktopWidgetEntry(args);

/// Handles the tray's "Add desktop widget" action. When the privacy lock is
/// unresolved or locked, brings the main window forward to unlock instead of
/// opening a new floating panel.
Future<void> handleTrayAddDesktopWidget({
  required PrivacyLockState lock,
  required DesktopShellService desktopShell,
  required Future<Object?> Function() addInstance,
}) async {
  if (!lock.initialized || (lock.enabled && lock.locked)) {
    await desktopShell.showMainWindow();
    return;
  }
  await addInstance();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Must run before the first saveWidgetData: iOS/macOS widgets read
  // UserDefaults(suiteName:) — without this the host app writes to the
  // wrong defaults and widgets stay empty. home_widget supports iOS here;
  // macOS goes through the Runner method-channel shim.
  if (isIOS || isMacOS) {
    try {
      await HomeWidget.setAppGroupId('group.com.dayspark.app');
    } catch (e) {
      debugPrint('home_widget: setAppGroupId error: $e');
    }
  }
  // Widget-button taps reach Dart through the interactivity callback
  // (T3 wires native buttons to `dayspark://` URIs). Only Android/iOS have
  // a supported home_widget implementation.
  if (supportsHomeWidget) {
    try {
      await HomeWidget.registerInteractivityCallback(
        widgetInteractivityCallback,
      );
    } catch (e) {
      debugPrint('home_widget: registerInteractivityCallback error: $e');
    }
  }
  // tz database + local location must be ready before any reminder can
  // schedule (initializeDatabase resets tz.local to UTC if run later).
  await NotificationService.ensureTimeZoneInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('FlutterError: ${details.exceptionAsString()}');
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Unhandled error: $error\n$stack');
    return true;
  };

  final desktopShell = createDesktopShellService();
  final container = ProviderContainer(
    overrides: [desktopShellServiceProvider.overrideWithValue(desktopShell)],
  );
  final database = container.read(databaseShutdownProvider);
  late final AppLifecycleListener exitListener;
  Future<void>? shutdownFuture;
  LocalMcpHandle? localMcp;
  Future<void> shutdownCore() => shutdownFuture ??= () async {
    await localMcp?.stop();
    // Stop every provider before closing: no new queries can start, and the
    // awaited close lets the database isolate finish sqlite3_close_v2 (and
    // its FFI callbacks) before the process exits.
    container.dispose();
    await database.close();
    exitListener.dispose();
  }();
  exitListener = AppLifecycleListener(
    onExitRequested: () async {
      await shutdownCore();
      await desktopShell.dispose();
      return AppExitResponse.exit;
    },
  );
  // Resolve the privacy lock before the first frame: an enabled lock always
  // starts locked, and the locked marker must be persisted before any widget
  // auto-refresh can write a snapshot. Masked surfaces (notifications/widget)
  // are applied right after runApp so startup isn't blocked on platform I/O.
  await container.read(privacyLockProvider.notifier).initialize(applySurfaces: false);
  runApp(
    UncontrolledProviderScope(container: container, child: const DaySparkApp()),
  );
  // Built-in local MCP: agents talk to the app's own database on loopback.
  unawaited(
    startLocalMcpServer(container.read(databaseProvider)).then(
      (handle) async {
        localMcp = handle;
        if (shutdownFuture != null) await handle.stop();
      },
      onError: (Object error, StackTrace stack) {
        debugPrint('local mcp start failed: $error\n$stack');
      },
    ),
  );
  // Windows tray, global hotkey and close-to-tray. Safe no-op elsewhere.
  unawaited(
    desktopShell.initialize(
      onCaptureRequested: () {
        unawaited(
          container
              .read(r9DesktopCaptureModeProvider.notifier)
              .requestCapture(),
        );
      },
      onCaptureDismissed: () {
        container.read(r9DesktopCaptureModeProvider.notifier).dismissByBlur();
      },
      onAddDesktopWidget: () {
        // P3-1: the tray's "Add desktop widget" adds one floating panel (or
        // re-shows the next free slot) and turns the widget switch on. When
        // locked, wake the main window to unlock instead.
        unawaited(
          handleTrayAddDesktopWidget(
            lock: container.read(privacyLockProvider),
            desktopShell: desktopShell,
            addInstance: () =>
                container.read(desktopWidgetRuntimeProvider).addInstance(),
          ),
        );
      },
      onHideToTray: () async {
        final lockNotifier = container.read(privacyLockProvider.notifier);
        await lockNotifier.initialize(applySurfaces: false);
        if (container.read(privacyLockProvider).enabled) {
          await lockNotifier.onLifecycleChanged(AppLifecycleState.paused);
        }
      },
      onQuit: shutdownCore,
    ),
  );
  // Native tray labels are baked into the OS menu at setup time; rebuild them
  // whenever the in-app language changes.
  container.listen<Locale?>(localeProvider, (_, next) {
    if (desktopShell is WindowsDesktopShellService) {
      unawaited(desktopShell.refreshTrayLocale(locale: next));
    }
  });
  if (container.read(privacyLockProvider).enabled) {
    unawaited(container.read(privacyLockProvider.notifier).applySurfaces());
  }
  // The plugin's restore pass is O(saved alarms) platform round-trips
  // (0.64-0.80 s with 12). Schedulers await the same future, so starting it
  // after the first frame removes the startup stall without dropping alarms.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(AlarmService.init());
  });
}

class DaySparkApp extends ConsumerWidget {
  const DaySparkApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // One-shot read: starts the write-driven widget refresh listener for
    // the app's lifetime (provider instance is cached by the container).
    ref.read(homeWidgetAutoRefreshProvider);
    // Same lifetime, same driver: the record bus reconciles reminder
    // notifications against each committed write (cold-start sweep included).
    ref.read(reminderReconcilerProvider);
    // System calendar two-way sync rides the same lifetime: local record
    // changes debounce-push into the dedicated system calendar and app resume
    // pulls system-side edits back.
    ref.read(systemCalendarSyncRuntimeProvider);
    // Sync engine (outbox drain + SSE + connectivity triggers); no-op
    // until a server base URL and tokens are configured.
    ref.read(syncRuntimeProvider);
    // OS background sync registration (WorkManager / BGAppRefreshTask);
    // arms only while signed in to the self-hosted server with sync enabled,
    // and cancels on logout or when a cloud-drive source (WebDAV) is active.
    // Watched, not read: a non-disposed provider only recomputes on gate
    // changes while it has a listener.
    ref.watch(backgroundSyncRuntimeProvider);
    // Trash retention: cold-start sweep plus a once-per-day sweep on resume,
    // both through the writers' hard-delete paths (outbox delete facts).
    ref.read(trashRetentionRuntimeProvider);
    // Device registration rides the same lifetime: reports this install once
    // it is logged in, so the account's device list is populated even for
    // installs that signed in before this feature existed.
    ref.watch(deviceRegistrationProvider);
    final themeMode = ref.watch(themeModeProvider);
    final style = ref.watch(themeStyleProvider);
    final accent = ref.watch(themeColorProvider);
    final locale = ref.watch(localeProvider);
    final textScale = ref.watch(textScaleOptionProvider);
    return ScrollConfiguration(
      behavior: AppScrollBehavior(),
      // Escape is not bound app-wide: a page that has unsaved work owns its
      // own escape handling, so the key cannot pop a form past its discard
      // confirmation.
      child: MaterialApp.router(
        title: 'DaySpark',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(
          accent: accent.light,
          palette: style.palette(Brightness.light),
        ),
        darkTheme: AppTheme.dark(
          accent: accent.dark,
          palette: style.palette(Brightness.dark),
        ),
        themeMode: themeMode,
        locale: locale,
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: AppRouter.router,
        builder: (context, child) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final media = MediaQuery.of(context);
          // Multiply the platform text scale by the app preference. The
          // clamp keeps extreme system settings from breaking dense grids.
          final systemFactor = media.textScaler.scale(14) / 14;
          final combined = TextScaler.linear(
            (systemFactor * textScale.factor).clamp(0.8, 1.6),
          );
          return MediaQuery(
            data: media.copyWith(textScaler: combined),
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
                statusBarIconBrightness:
                    dark ? Brightness.light : Brightness.dark,
                statusBarBrightness:
                    dark ? Brightness.dark : Brightness.light,
                systemNavigationBarIconBrightness:
                    dark ? Brightness.light : Brightness.dark,
                systemNavigationBarDividerColor: Colors.transparent,
              ),
              child: PrivacyLockGate(child: child ?? const SizedBox.shrink()),
            ),
          );
        },
      ),
    );
  }
}
