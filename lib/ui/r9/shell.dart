import 'dart:async';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/router/app_router.dart';
import '../../core/security/notification_masking.dart';
import '../../data/local/database/app_database.dart';
import '../../domain/providers/calendar_view_provider.dart';
import '../../domain/providers/database_provider.dart';
import '../../domain/navigation/start_view.dart';
import '../../domain/providers/locale_provider.dart';
import '../../domain/providers/onboarding_provider.dart';
import '../../domain/providers/privacy_lock_provider.dart';
import '../../domain/providers/record_bus_provider.dart';
import '../../domain/providers/cloud_sync_provider.dart';
import '../../domain/providers/shortcuts_provider.dart';
import '../../domain/providers/system_calendar_provider.dart';
import '../../domain/providers/theme_provider.dart';
import '../../domain/providers/todos_provider.dart';
import '../../domain/records/todo_occurrence.dart';
import '../../infrastructure/platform/deep_link_intake.dart';
import '../../infrastructure/platform/home_widget_interactivity.dart';
import '../../infrastructure/platform/notification_service.dart';
import '../../infrastructure/platform/shared_text_intake.dart';
import '../../l10n/r9_locale.dart';
import '../../l10n/r9_strings.dart';
import 'ai_entry.dart';
import 'composer_draft.dart';
import 'data.dart';
import 'desktop_capture.dart';
import 'feedback.dart';
import 'format.dart';
import 'pages/account_page.dart';
import 'pages/ai_page.dart';
import 'pages/stats_page.dart';
import 'pages/system_calendar_page.dart';
import 'pages/calendar_page.dart';
import 'pages/capture.dart';
import 'pages/composer.dart';
import 'pages/detail_page.dart';
import 'pages/me_page.dart';
import 'pages/onboarding.dart';
import 'pages/recurring_page.dart';
import 'pages/search_page.dart';
import 'pages/settings/settings_common.dart';
import 'pages/settings_page.dart';
import 'pages/today_page.dart';
import 'pages/todo_page.dart';
import 'primitives.dart';
import 'quick_add.dart';
import 'state.dart';
import 'tokens.dart';

class R9AppShell extends ConsumerStatefulWidget {
  const R9AppShell({super.key, this.initialQuery = const {}});

  final Map<String, String> initialQuery;

  @override
  ConsumerState<R9AppShell> createState() => _R9AppShellState();
}

class _R9AppShellState extends ConsumerState<R9AppShell>
    with WidgetsBindingObserver {
  final FocusNode _shellFocus = FocusNode(debugLabel: 'r9-shell');
  Timer? _ticker;
  bool _applied = false;
  SharedTextIntake? _sharedIntake;
  DeepLinkIntake? _deepLinkIntake;
  Object? _deepLinkToken;
  static Object? _activeDeepLinkOwner;

  /// One-shot values carried by a deep link. The search query is cleared after
  /// the overlay has consumed it, so a later manual search does not resurrect
  /// the linked query.
  String? _launchSearchQuery;
  bool _aiStartInChat = false;

  @override
  void initState() {
    super.initState();
    _launchSearchQuery = widget.initialQuery['q'];
    _aiStartInChat = widget.initialQuery['aimode'] == 'chat';
    void refreshClock() {
      if (!mounted) return;
      final now = DateTime.now();
      final current = ref.read(r9ClockProvider);
      // A test may pin the clock to a future instant; never move it backwards.
      if (now.isAfter(current)) {
        ref.read(r9ClockProvider.notifier).state = now;
      }
    }

    _ticker = Timer.periodic(const Duration(seconds: 30), (_) => refreshClock());
    // WidgetsBindingObserver instead of AppLifecycleListener: the latter
    // asserts on shortened lifecycle sequences (inactive → paused) that tests
    // and some platforms emit without the intermediate hidden state.
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _wireDeepLinkIntake();
      _applyInitial();
      _wireNativeEntryPoints();
      _wireSharedTextIntake();
    });
  }

  @override
  void didUpdateWidget(covariant R9AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A second deep link while the app is already running updates the existing
    // shell's query. Without this, only the first link of a session worked.
    if (!mapEquals(oldWidget.initialQuery, widget.initialQuery)) {
      _launchSearchQuery = widget.initialQuery['q'];
      _aiStartInChat = widget.initialQuery['aimode'] == 'chat';
      // Applying a link mutates providers, which is illegal during a widget
      // life-cycle callback. Defer one microtask so the tree finishes
      // building first; consecutive links each apply in order.
      final next = widget.initialQuery;
      Future.microtask(() {
        if (mounted) unawaited(_applyQuery(next, first: false));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final now = DateTime.now();
      final current = ref.read(r9ClockProvider);
      if (now.isAfter(current)) {
        ref.read(r9ClockProvider.notifier).state = now;
      }
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _shellFocus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    // Only clear the singleton if this shell is still its owner; a newer
    // shell may already have replaced the callbacks.
    final service = NotificationService();
    service.onNotificationTapped = null;
    service.onNotificationAction = null;
    _sharedIntake?.setListener(null);
    if (_deepLinkToken != null &&
        identical(_activeDeepLinkOwner, _deepLinkToken)) {
      _deepLinkIntake?.setListener(null);
      _activeDeepLinkOwner = null;
    }
    super.dispose();
  }

  void _wireDeepLinkIntake() {
    if (!mounted) return;
    final intake = ref.read(deepLinkIntakeProvider);
    _deepLinkIntake = intake;
    final token = _deepLinkToken = Object();
    _activeDeepLinkOwner = token;
    intake.setListener((raw) {
      if (!mounted || !identical(_activeDeepLinkOwner, token)) return;
      _navigateDeepLink(raw, isLive: true);
    });
  }

  bool _navigateDeepLink(String raw, {bool isLive = false}) {
    final location = widgetDeepLinkLocation(Uri.tryParse(raw));
    if (location == null) return false;
    final resolved = appRouterInitialLocation(raw);
    if (resolved == '/') {
      if (isLive) {
        AppRouter.router.go('/');
        unawaited(_applyQuery(const {}, first: false));
        return true;
      }
      return false;
    }
    final targetUri = Uri.parse(resolved);
    final currentUri = AppRouter.router.routerDelegate.currentConfiguration.uri;
    if (isLive &&
        targetUri.path == currentUri.path &&
        mapEquals(targetUri.queryParameters, currentUri.queryParameters)) {
      final query = targetUri.path == '/quick-add'
          ? quickAddInitialQuery(targetUri.queryParameters)
          : targetUri.queryParameters;
      unawaited(_applyQuery(query, first: false));
      return true;
    }
    AppRouter.router.go(resolved);
    return true;
  }

  void _applyInitial() {
    if (_applied || !mounted) return;
    _applied = true;
    unawaited(_consumeInitialOrApply());
  }

  Future<void> _consumeInitialOrApply() async {
    final intake = _deepLinkIntake;
    final pending = intake == null
        ? await ref.read(deepLinkIntakeProvider).consumeInitial()
        : await intake.consumeInitial();
    if (!mounted) return;
    if (pending != null && _navigateDeepLink(pending)) return;
    unawaited(_applyQuery(widget.initialQuery, first: true));
  }

  Future<void> _applyQuery(
    Map<String, String> query, {
    required bool first,
  }) async {
    if (!mounted) return;
    // Deep links must have no effect until the privacy lock is released. They
    // park here and apply automatically right after unlock or disable.
    await ref.read(privacyLockProvider.notifier).waitUntilUnlocked();
    if (!mounted) return;
    // A target deep link (detail/overlay) hides the composer surface without
    // discarding the live draft, so it cannot cover the linked destination.
    if (query['composer'] == null &&
        ref.read(r9ComposerProvider) != null &&
        ref.read(r9ComposerOpenProvider)) {
      ref.read(r9ComposerOpenProvider.notifier).state = false;
    }
    if (query['composer'] == null &&
        (query['tab'] != null ||
            (query['open'] != null && query['open'] != 'search') ||
            query['view'] != null ||
            query['date'] != null ||
            query['calview'] != null)) {
      if (ref.read(r9SearchProvider).returnPending) {
        ref.read(r9SearchProvider.notifier).consumeReturn();
      }
    }
    final workspace = ref.read(r9WorkspaceProvider.notifier);

    final tab = query['tab'];
    final view = switch (tab) {
      '0' || 'today' => R9View.today,
      '1' || 'calendar' => R9View.calendar,
      '2' || 'todo' => R9View.todo,
      'me' => R9View.me,
      _ => null,
    };
    if (view != null) {
      workspace.setView(view);
    } else if (first &&
        tab == null &&
        query['open'] == null &&
        query['composer'] == null) {
      // The start page is one workspace view persisted under `default_tab`
      // (legacy three-tab values are mapped by parseStartView). The workspace
      // notifier restores it in the background; read the same preference here
      // so the one-shot launch lands on it before the async restore settles.
      SharedPreferences.getInstance().then((prefs) {
        if (!mounted) return;
        final current = ref.read(r9WorkspaceProvider);
        if (current.hasDetail ||
            current.overlay != R9Overlay.none ||
            ref.read(r9ComposerProvider) != null) {
          return;
        }
        final preferred = parseStartView(prefs.getString(defaultTabPrefKey));
        workspace.setStartView(preferred);
        if (preferred != R9View.today) workspace.setView(preferred);
      });
    }

    final date = DateTime.tryParse(query['date'] ?? '');
    if (date != null) workspace.setBrowseDate(date);

    final todoMode = switch (query['view']) {
      'all' => R9TodoMode.all,
      'inbox' => R9TodoMode.unscheduled,
      'due' => R9TodoMode.due,
      _ => null,
    };
    if (todoMode != null) workspace.setTodoMode(todoMode);

    // Acceptance deep links mirror `tab`/`view`: `calview=month|week|day`
    // opens the calendar at that density (the prototype's `S.mobCalView`).
    final calView = switch (query['calview']) {
      'month' => CalendarViewMode.month,
      'week' => CalendarViewMode.week,
      'day' => CalendarViewMode.day,
      _ => null,
    };
    if (calView != null) {
      ref.read(calendarViewModeProvider.notifier).setViewMode(calView);
    }

    final open = query['open'];
    if (open == 'todo') {
      final id = int.tryParse(query['id'] ?? '');
      if (id != null) {
        workspace.setView(R9View.todo);
        workspace.openTodo(id, occurrence: query['occurrence']);
      }
    } else if (open == 'event') {
      final id = int.tryParse(query['id'] ?? '');
      if (id != null) {
        final occurrence = int.tryParse(query['occurrenceStart'] ?? '');
        workspace.setView(R9View.calendar);
        workspace.openEvent(
          id,
          occurrenceStart: occurrence == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(occurrence),
        );
      }
    } else if (open != null) {
      final overlay = switch (open) {
        'settings' => R9Overlay.settings,
        'account' => R9Overlay.account,
        'search' => R9Overlay.search,
        'ai' => R9Overlay.ai,
        'recurring' => R9Overlay.recurring,
        _ => null,
      };
      if (overlay != null) {
        if (overlay == R9Overlay.search) {
          final linkQuery = (query['q'] ?? '').trim();
          if (linkQuery.isNotEmpty) {
            _launchSearchQuery = linkQuery;
            ref
                .read(r9SearchProvider.notifier)
                .open(ref.read(r9WorkspaceProvider).view);
            ref.read(r9SearchProvider.notifier).setQuery(linkQuery);
          }
        }
        workspace.openOverlay(overlay, settingsSection: query['section']);
      }
    }

    if (query['composer'] != null) {
      await r9OpenComposerFromQuery(ref, query, first: first);
    }
  }

  /// Text shared from another app opens the quick capture prefilled. The
  /// intake lives for the shell's lifetime; the initial text is consumed once
  /// so a restart does not reopen the same draft.
  void _wireSharedTextIntake() {
    if (!mounted) return;
    final intake = ref.read(sharedTextIntakeProvider);
    _sharedIntake = intake;
    intake.setListener((text) => unawaited(_openSharedText(text)));
    unawaited(
      intake.consumeInitial().then((text) {
        if (text != null) unawaited(_openSharedText(text));
      }),
    );
  }

  Future<void> _openSharedText(String text) async {
    final query = sharedTextComposerQuery(text);
    if (query == null) return;
    await ref.read(privacyLockProvider.notifier).waitUntilUnlocked();
    if (!mounted) return;
    await r9OpenComposerFromQuery(ref, query, first: false);
  }

  /// Notification taps and actions are native entry points like deep links.
  /// NotificationService keeps one set of callbacks, so the live shell owns
  /// them for its whole lifetime.
  void _wireNativeEntryPoints() {
    final service = NotificationService();
    service.onNotificationTapped =
        (parentId, parentType, {occurrenceId}) async {
          await ref.read(privacyLockProvider.notifier).waitUntilUnlocked();
          if (!mounted) return;
          if (ref.read(r9ComposerProvider) != null &&
              ref.read(r9ComposerOpenProvider)) {
            ref.read(r9ComposerOpenProvider.notifier).state = false;
          }
          if (ref.read(r9SearchProvider).returnPending) {
            ref.read(r9SearchProvider.notifier).consumeReturn();
          }
          final workspace = ref.read(r9WorkspaceProvider.notifier);
          if (parentType == 'event') {
            workspace.setView(R9View.calendar);
            workspace.openEvent(
              parentId,
              occurrenceStart: _r9ParseInstant(occurrenceId),
            );
          } else if (parentType == 'todo') {
            workspace.setView(R9View.todo);
            workspace.openTodo(parentId, occurrence: occurrenceId);
          }
        };
    service.onNotificationAction =
        (actionId, parentId, parentType, reminderId, {occurrenceId}) async {
          if (!mounted || ref.read(privacyLockProvider).locked) return;
          final db = ref.read(databaseProvider);
          // A notification can outlive the record it named (deleted, resynced,
          // or re-created). Validate the action against current data before
          // writing anything, so an old notification never acts on a new row.
          if (reminderId != null) {
            final reminder = await (db.select(
              db.reminders,
            )..where((row) => row.id.equals(reminderId))).getSingleOrNull();
            if (!mounted || ref.read(privacyLockProvider).locked) return;
            if (reminder == null ||
                reminder.parentType != parentType ||
                reminder.parentId != parentId) {
              return;
            }
          }
          if (actionId == NotificationActions.markComplete &&
              parentType == 'todo') {
            final todo = await (db.select(
              db.todos,
            )..where((row) => row.id.equals(parentId))).getSingleOrNull();
            if (!mounted || ref.read(privacyLockProvider).locked) return;
            if (todo == null || todo.deletedAt != null) return;
            final recurring = r9TodoRecurring(todo);
            if (recurring && (occurrenceId == null || occurrenceId.isEmpty)) {
              // An old notification or a series-level reminder has no instance
              // identity; completing the series would be a guess.
              ref.read(r9WorkspaceProvider.notifier)
                ..setView(R9View.todo)
                ..openTodo(parentId);
              ScaffoldMessenger.of(context).showR9SnackBar(
                SnackBar(content: Text(r9s.chooseOccurrenceToComplete)),
              );
              return;
            }
            if (recurring && occurrenceId != null) {
              // The rule may have changed since this notification was
              // scheduled; a settled/absent occurrence is a no-op, not a
              // write against whatever instance now has the same ordinal.
              if (!await _occurrenceStillPending(db, todo.id, occurrenceId)) {
                return;
              }
              if (!mounted || ref.read(privacyLockProvider).locked) return;
            }
            try {
              await ref.read(toggleTodoProvider)(
                id: parentId,
                isCompleted: true,
                occurrenceId: recurring ? occurrenceId : null,
              );
            } catch (error) {
              debugPrint('shell: notification complete failed: $error');
              if (mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showR9SnackBar(SnackBar(content: Text(r9s.completionFailed)));
              }
            }
            if (mounted) {
              unawaited(ref.read(reminderReconcilerProvider).reconcileAll());
            }
          } else if (actionId == NotificationActions.snooze) {
            if (reminderId == null) return;
            final rawTitle = await _notificationTitle(db, parentType, parentId);
            if (!mounted || ref.read(privacyLockProvider).locked) return;
            final masking = const NotificationMasking();
            final masked = await masking.isActive();
            if (!mounted || ref.read(privacyLockProvider).locked) return;
            final locale = Locale(R9Locale.code);
            final rawFallback =
                rawTitle ?? (parentType == 'event' ? r9s.event : r9s.todo);
            final title = masking.title(
              rawFallback,
              active: masked,
              locale: locale,
            );
            final newTime = DateTime.now().add(const Duration(hours: 1));
            await NotificationService().snooze(
              // Snooze owns its own slot. Reusing the series id made the next
              // series occurrence and the snooze overwrite each other.
              id: snoozeSlotId(reminderId),
              title: title,
              body: masking.body(
                r9s.snoozedReminder,
                active: masked,
                locale: locale,
              ),
              scheduledTime: newTime,
              payload: NotificationPayload(
                parentType: parentType,
                parentId: parentId,
                reminderId: reminderId,
                occurrenceId: occurrenceId,
                kind: NotificationKind.snooze,
                fireAt: newTime,
              ).encode(),
            );
            if (mounted) {
              unawaited(ref.read(reminderReconcilerProvider).reconcileAll());
            }
          }
        };
  }

  /// Whether the occurrence named by a notification is still one the user may
  /// complete: it exists in the series and has not already been settled.
  Future<bool> _occurrenceStillPending(
    AppDatabase db,
    int todoId,
    String occurrenceId,
  ) async {
    final todo = await (db.select(
      db.todos,
    )..where((row) => row.id.equals(todoId))).getSingleOrNull();
    if (todo == null || todo.syncId == null) return false;
    if (!isOccurrenceStillValidForSeries(todo, occurrenceId)) return false;
    final state =
        await (db.select(db.taskInstanceStates)
              ..where((row) => row.todoSyncId.equals(todo.syncId!))
              ..where((row) => row.occurrenceId.equals(occurrenceId)))
            .getSingleOrNull();
    if (state == null) return true;
    return state.status != 'completed' && state.status != 'skipped';
  }

  Future<String?> _notificationTitle(
    AppDatabase db,
    String parentType,
    int parentId,
  ) async {
    try {
      if (parentType == 'event') {
        final event = await (db.select(
          db.events,
        )..where((row) => row.id.equals(parentId))).getSingleOrNull();
        return event?.summary;
      }
      final todo = await (db.select(
        db.todos,
      )..where((row) => row.id.equals(parentId))).getSingleOrNull();
      return todo?.summary;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<PrivacyLockState>(privacyLockProvider, (previous, next) {
      bool isBlocked(PrivacyLockState s) =>
          !s.initialized || s.locked || (s.enabled && s.showAppSwitcherCover);
      final wasBlocked = previous == null || isBlocked(previous);
      if (wasBlocked && !isBlocked(next)) {
        _restoreShellFocusIfIdle();
      }
    });
    ref.listen(localeProvider, (previous, next) {
      if (previous != next) {
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.clearSnackBars();
        messenger?.removeCurrentSnackBar();
      }
    });
    ref.listen<R9Workspace>(r9WorkspaceProvider, (previous, next) {
      final wasCalendar =
          previous?.overlay == R9Overlay.none &&
          previous?.view == R9View.calendar;
      final isCalendar =
          next.overlay == R9Overlay.none && next.view == R9View.calendar;
      if (!wasCalendar && isCalendar) {
        // Page visible: refresh the system overlay and pull system-side edits.
        ref.read(systemCalendarSyncRuntimeProvider).requestSync();
        ref.invalidate(systemCalendarOverlayRevisionProvider);
      }
      // Collapse an open composer (preserving its draft) when navigation moves
      // to a surface where it should not remain open underneath.
      final size = MediaQuery.sizeOf(context);
      final isDesktop = size.width >= R9Size.desktopBreakpoint;
      final enteredOverlay =
          previous?.overlay != next.overlay && next.overlay != R9Overlay.none;
      final enteredMe = previous?.view != R9View.me && next.view == R9View.me;
      final enteredNarrowDetail =
          isDesktop &&
          size.width < R9Size.narrowDesktop &&
          !(previous?.hasDetail ?? false) &&
          next.hasDetail;
      if ((enteredOverlay || enteredMe || enteredNarrowDetail) &&
          !ref.read(r9DesktopCaptureModeProvider) &&
          ref.read(r9ComposerProvider) != null &&
          ref.read(r9ComposerOpenProvider)) {
        ref.read(r9ComposerOpenProvider.notifier).state = false;
      }
      // Return keyboard focus to the shell after an overlay or detail closes
      // so single-key shortcuts and Escape keep working immediately.
      final closedOverlay =
          previous != null &&
          previous.overlay != R9Overlay.none &&
          next.overlay == R9Overlay.none;
      final closedDetail = (previous?.hasDetail ?? false) && !next.hasDetail;
      if (closedOverlay || closedDetail) {
        _restoreShellFocusIfIdle();
      }
    });
    ref.listen<bool>(r9ComposerOpenProvider, (previous, next) {
      if (previous == true && !next) {
        _restoreShellFocusIfIdle();
      }
    });
    ref.listen<R9ComposerDraft?>(r9ComposerProvider, (previous, next) {
      if (previous != null && next == null) {
        if (previous.fromSearch) {
          // A discard path calls reopenSearch() synchronously right after
          // close(); check in a microtask so only a successful submit (which
          // leaves returnPending stranded) consumes it.
          Future.microtask(() {
            if (!mounted) return;
            if (ref.read(r9ComposerProvider) == null &&
                ref.read(r9WorkspaceProvider).overlay != R9Overlay.search &&
                ref.read(r9SearchProvider).returnPending) {
              ref.read(r9SearchProvider.notifier).consumeReturn();
            }
          });
        }
        _restoreShellFocusIfIdle();
      }
    });
    R9Locale.code = Localizations.localeOf(context).languageCode;
    final workspace = ref.watch(r9WorkspaceProvider);
    // The search page consumed the linked query when it was built this frame;
    // drop it afterwards so a later manual search starts clean.
    if (workspace.overlay == R9Overlay.search && _launchSearchQuery != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _launchSearchQuery != null) {
          setState(() => _launchSearchQuery = null);
        }
      });
    }
    final desktop = context.r9Desktop;
    final width = MediaQuery.sizeOf(context).width;
    final ds = context.r9;
    final draft = ref.watch(r9ComposerProvider);
    final open = ref.watch(r9ComposerOpenProvider);
    final composerVisible = _isComposerVisible(
      workspace,
      draft,
      open,
      desktop: desktop,
      width: width,
    );
    final captureVisible = draft != null && open && draft.capture;
    final fullComposerVisible =
        composerVisible && draft != null && !draft.capture;
    final desktopCapture = ref.watch(r9DesktopCaptureModeProvider);
    final onboardingSeen = ref.watch(onboardingSeenProvider);
    // First-run guide (R12 B3.5): shown once over the shell, never over an
    // open composer, detail, overlay or compact capture window.
    final showOnboarding =
        onboardingSeen == false &&
        !desktopCapture &&
        !composerVisible &&
        workspace.overlay == R9Overlay.none &&
        !workspace.hasDetail;

    if (desktopCapture) {
      // Compact always-on-top L0 window: hide the main top bar and mobile dock
      // so the capture surface owns the whole window.
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) cancelR9Capture(ref);
        },
        child: Scaffold(
          backgroundColor: ds.bg,
          body: SafeArea(
            child: Focus(
              focusNode: _shellFocus,
              autofocus: true,
              onKeyEvent: _onKey,
              child: const Stack(
                children: [
                  Positioned.fill(
                    child: R9CaptureSurface(mobile: false, compact: true),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final workspaceView = switch (workspace.overlay) {
      R9Overlay.settings => R9SettingsPage(
        initialSection: _settingsSection(workspace.settingsSection),
      ),
      R9Overlay.account => const R9AccountPage(),
      R9Overlay.search => R9SearchPage(initialQuery: _launchSearchQuery),
      R9Overlay.ai => R9AiPage(startInChat: _aiStartInChat),
      R9Overlay.stats => const R9StatsPage(),
      R9Overlay.systemCalendar => const R9SystemCalendarPage(),
      R9Overlay.recurring => const R9RecurringPage(),
      R9Overlay.none => switch (workspace.view) {
        R9View.today => const TodayPage(),
        R9View.todo => const TodoPage(),
        R9View.calendar => const CalendarPage(),
        R9View.me => const R9MePage(),
      },
    };

    // The prototype keeps the inspector beside the page only when the window
    // can hold three columns. Below that it replaces the page, with a back
    // affordance, instead of squeezing the timeline into a strip.
    final detailAsPane = desktop && width >= R9Size.narrowDesktop;
    final detailKey = _detailKey(workspace);
    final showDesktopSplit =
        desktop &&
        workspace.overlay == R9Overlay.none &&
        workspace.hasDetail &&
        detailAsPane;
    final showNarrowDesktopDetail =
        desktop &&
        workspace.overlay == R9Overlay.none &&
        workspace.hasDetail &&
        !detailAsPane;
    final desktopBody =
        workspace.overlay != R9Overlay.none &&
            workspace.overlay != R9Overlay.search
        ? workspaceView
        : showNarrowDesktopDetail
        ? const R9DetailPane(mobile: true)
        : Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Keep the desktop workspace inside one stable Row/KeyedSubtree
              // so opening, switching or closing the right detail pane never
              // unmounts or resets the left page.
              Expanded(
                child: KeyedSubtree(
                  key: ValueKey('view-${workspace.view.name}'),
                  child: workspace.overlay == R9Overlay.search
                      // Prototype `.search-ov` is `position:fixed;inset:0` —
                      // it dims the top bar too and centres the panel at 12%
                      // of the viewport. The live workspace stays mounted
                      // underneath so Esc returns exactly where the user was.
                      ? _workspaceView(context, ref, workspace)
                      : workspaceView,
                ),
              ),
              if (showDesktopSplit)
                R9DetailPane(
                  key: ValueKey('detail-$detailKey'),
                  mobile: false,
                ),
            ],
          );

    final mobileBody = workspace.overlay != R9Overlay.none
        ? workspaceView
        : workspace.hasDetail
        ? const R9DetailPane(mobile: true)
        : switch (workspace.view) {
            R9View.today => const TodayPage(),
            R9View.todo => const TodoPage(),
            R9View.calendar => const CalendarPage(),
            R9View.me => const R9MePage(),
          };

    final bodyKey = _bodyKey(
      workspace,
      desktop: desktop,
      detailAsPane: detailAsPane,
    );
    final bodyChild = KeyedSubtree(
      key: ValueKey(bodyKey),
      child: desktop ? desktopBody : mobileBody,
    );
    final animatedBody = R9Motion.reduce(context)
        ? bodyChild
        : AnimatedSwitcher(
            duration: R9Motion.page,
            reverseDuration: R9Motion.pageOut,
            switchInCurve: R9Motion.enter,
            switchOutCurve: R9Motion.exit,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              fit: StackFit.expand,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            transitionBuilder: (child, animation) {
              final slide = Tween<Offset>(
                begin: const Offset(0.02, 0),
                end: Offset.zero,
              ).animate(animation);
              return FadeTransition(
                opacity: animation,
                child: SlideTransition(position: slide, child: child),
              );
            },
            child: bodyChild,
          );

    final canDismissInternal =
        composerVisible ||
        workspace.overlay != R9Overlay.none ||
        workspace.hasDetail ||
        workspace.hasViewHistory;
    return PopScope(
      // Android's system back gesture/button closes the topmost in-shell
      // layer (composer, overlay, detail) before leaving the app. Modal
      // editors, sheets and dialogs are separate routes, so Navigator pops
      // them first.
      canPop: !canDismissInternal,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: ds.bg,
        body: SafeArea(
          child: Focus(
            focusNode: _shellFocus,
            autofocus: true,
            onKeyEvent: _onKey,
            child: Stack(
              children: [
                Column(
                  children: [
                    if (desktop) _topBar(context, ref),
                    Expanded(child: animatedBody),
                    if (!desktop &&
                        !workspace.hasDetail &&
                        workspace.overlay == R9Overlay.none &&
                        !composerVisible)
                      _dock(context, ref, workspace.view),
                  ],
                ),
                if (captureVisible)
                  Positioned.fill(child: R9CaptureSurface(mobile: !desktop)),
                if (!desktop && fullComposerVisible)
                  const Positioned.fill(child: R9ComposerSurface(mobile: true)),
                // `.search-ov{position:fixed;inset:0}` covers the top bar as
                // well; mounting it at the root keeps the panel's 12vh offset
                // measured from the real viewport instead of the body area
                // below the bar.
                if (desktop && workspace.overlay == R9Overlay.search)
                  Positioned.fill(
                    child: R9SearchPage(
                      overlay: true,
                      initialQuery: _launchSearchQuery,
                    ),
                  ),
                if (showOnboarding) const R9OnboardingOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _detailKey(R9Workspace workspace) => workspace.todoDetailId != null
      ? 'todo-${workspace.todoDetailId}-${workspace.todoOccurrence ?? ''}'
      : 'event-${workspace.eventDetailId}-'
            '${workspace.eventOccurrenceStart?.millisecondsSinceEpoch ?? ''}';

  /// True when the composer surface is actually mounted and visible to the
  /// user, preventing an off-screen inline composer from swallowing Escape or
  /// shortcuts on overlays, Me or narrow-desktop details.
  bool _isComposerVisible(
    R9Workspace workspace,
    R9ComposerDraft? draft,
    bool open, {
    required bool desktop,
    required double width,
  }) {
    if (draft == null || !open) return false;
    if (draft.capture) return true;
    if (!desktop) return true;
    if (workspace.overlay != R9Overlay.none) return false;
    if (workspace.view == R9View.me) return false;
    if (width < R9Size.narrowDesktop && workspace.hasDetail) return false;
    return true;
  }

  void _restoreShellFocusIfIdle() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lock = ref.read(privacyLockProvider);
      if (!lock.initialized ||
          lock.locked ||
          (lock.enabled && lock.showAppSwitcherCover)) {
        return;
      }
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) return;
      if (isEditingFocusActive()) return;
      final workspace = ref.read(r9WorkspaceProvider);
      if (workspace.overlay == R9Overlay.search) return;
      final size = MediaQuery.sizeOf(context);
      final isDesktop = size.width >= R9Size.desktopBreakpoint;
      if (_isComposerVisible(
        workspace,
        ref.read(r9ComposerProvider),
        ref.read(r9ComposerOpenProvider),
        desktop: isDesktop,
        width: size.width,
      )) {
        return;
      }
      if (!_shellFocus.hasFocus) {
        _shellFocus.requestFocus();
      }
    });
  }

  /// A stable identity for the page currently shown in the shell body.
  /// Settings sub-sections and view filters keep the same key so only real
  /// page changes cross-fade. Wide desktop keeps `'view-${view.name}'` while
  /// opening, switching or closing the side detail pane or Search overlay.
  String _bodyKey(
    R9Workspace workspace, {
    required bool desktop,
    required bool detailAsPane,
  }) {
    final detailKey = _detailKey(workspace);
    if (desktop) {
      if (workspace.overlay != R9Overlay.none &&
          workspace.overlay != R9Overlay.search) {
        return 'overlay-${workspace.overlay.name}';
      }
      if (workspace.overlay == R9Overlay.none &&
          workspace.hasDetail &&
          !detailAsPane) {
        return 'detail-$detailKey';
      }
      return 'view-${workspace.view.name}';
    }
    if (workspace.overlay != R9Overlay.none) {
      return 'overlay-${workspace.overlay.name}';
    }
    if (workspace.hasDetail) return 'detail-$detailKey';
    return 'view-${workspace.view.name}';
  }

  void _handleBack() {
    final workspace = ref.read(r9WorkspaceProvider);
    final notifier = ref.read(r9WorkspaceProvider.notifier);
    final draft = ref.read(r9ComposerProvider);
    final size = MediaQuery.sizeOf(context);
    final composerOpen = _isComposerVisible(
      workspace,
      draft,
      ref.read(r9ComposerOpenProvider),
      desktop: size.width >= R9Size.desktopBreakpoint,
      width: size.width,
    );
    if (composerOpen && draft != null) {
      if (draft.capture) {
        // Capture cancel keeps a resumed live draft and discards an untouched
        // L0 draft; the surface closes either way.
        cancelR9Capture(ref);
      } else {
        // Same semantics as the composer's minimize control: keep the draft,
        // hide the surface, and return to Search when it was opened from there.
        ref.read(r9ComposerOpenProvider.notifier).state = false;
      }
      if (draft.fromSearch && ref.read(r9SearchProvider).returnPending) {
        notifier.reopenSearch();
      }
      return;
    }
    if (workspace.overlay != R9Overlay.none) {
      if (!_closeSettingsSubpage(workspace)) notifier.closeOverlay();
      return;
    }
    if (workspace.hasDetail) {
      notifier.closeDetail();
      return;
    }
    if (workspace.hasViewHistory) {
      notifier.popView();
    }
  }

  /// AI configuration is reached from the assistant page and shows a back
  /// entry to it. System back / Escape must mirror that first step instead of
  /// dropping the whole Settings overlay.
  bool _closeSettingsSubpage(R9Workspace workspace) {
    if (workspace.overlay != R9Overlay.settings) return false;
    if (_settingsSection(workspace.settingsSection) != R9SettingsSection.ai) {
      return false;
    }
    ref.read(r9WorkspaceProvider.notifier).openOverlay(R9Overlay.ai);
    return true;
  }

  /// The live workspace for [workspace.view], used behind the desktop Search
  /// overlay.
  Widget _workspaceView(
    BuildContext context,
    WidgetRef ref,
    R9Workspace workspace,
  ) {
    return switch (workspace.view) {
      R9View.today => const TodayPage(),
      R9View.todo => const TodoPage(),
      R9View.calendar => const CalendarPage(),
      R9View.me => const R9MePage(),
    };
  }

  /// Map a saved section name to the settings enum so Me → About can land on
  /// the About pane. Unknown or absent names let the page pick its first
  /// section.
  R9SettingsSection? _settingsSection(String? name) {
    if (name == null) return null;
    for (final section in R9SettingsSection.values) {
      if (section.name == name) return section;
    }
    return null;
  }

  Widget _topBar(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final narrow = context.r9NarrowDesktop;
    final workspace = ref.watch(r9WorkspaceProvider);
    final now = ref.watch(r9ClockProvider);
    final sync = ref.watch(activeSyncStatusProvider);
    final syncConfigured = ref.watch(syncConfiguredProvider);
    final pendingSync = ref.watch(r9PendingSyncCountProvider).valueOrNull ?? 0;
    // Prototype rule: the dot is green only when the active transport is
    // configured AND the last round actually finished cleanly *and* nothing
    // is still queued. One shared state keeps the top bar, Me and Account
    // from describing the same situation differently.
    final syncState = r9SyncStateOf(
      configured: syncConfigured,
      status: sync,
      pending: pendingSync,
    );
    final syncLabel = switch (syncState) {
      R9SyncState.localOnly => r9s.localOnly,
      R9SyncState.syncing => r9s.syncing,
      R9SyncState.synced => r9s.synced,
      R9SyncState.waiting => r9s.syncWaiting,
      R9SyncState.offline => r9s.syncOffline,
      R9SyncState.authRequired => r9s.syncAuthRequired,
      R9SyncState.rejected => r9s.syncRejected,
      R9SyncState.failed => r9s.syncFailed,
    };
    final syncTone = switch (syncState) {
      R9SyncState.localOnly => ds.faint,
      R9SyncState.synced => ds.success,
      R9SyncState.offline => ds.warn,
      R9SyncState.authRequired ||
      R9SyncState.rejected ||
      R9SyncState.failed => ds.danger,
      R9SyncState.syncing || R9SyncState.waiting => ds.primary,
    };
    final syncNeedsAttention =
        syncState == R9SyncState.authRequired ||
        syncState == R9SyncState.rejected ||
        syncState == R9SyncState.failed;
    // Only an auxiliary surface clears the workspace highlight. An open detail
    // pane is still the same workspace, so the nav keeps its selected state.
    final activeWorkspace = workspace.overlay == R9Overlay.none;
    final resolvedSection = _settingsSection(workspace.settingsSection);
    final syncActive =
        workspace.overlay == R9Overlay.account ||
        (workspace.overlay == R9Overlay.settings &&
            resolvedSection == R9SettingsSection.account);
    final settingsActive =
        workspace.overlay == R9Overlay.settings && !syncActive;

    return Container(
      height: R9Size.topBarHeight,
      padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 26),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: ds.line)),
      ),
      child: Row(
        children: [
          const R9BrandMark(size: 22),
          const SizedBox(width: 9),
          Text(
            'DaySpark',
            style: R9Type.meta.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: ds.ink,
              letterSpacing: 0.1,
            ),
          ),
          SizedBox(width: narrow ? 16 : 26),
          // Same persisted order as the mobile dock; `me` is desktop-hidden
          // because account/sync and preferences live in the top-bar sync pill
          // and Settings rail.
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: _TopBarTabs(activeWorkspace: activeWorkspace),
            ),
          ),
          _SearchButton(
            active: workspace.overlay == R9Overlay.search,
            onTap: () {
              final current = ref.read(r9WorkspaceProvider);
              final notifier = ref.read(r9WorkspaceProvider.notifier);
              final size = MediaQuery.sizeOf(context);
              final composerOpen = _isComposerVisible(
                current,
                ref.read(r9ComposerProvider),
                ref.read(r9ComposerOpenProvider),
                desktop: size.width >= R9Size.desktopBreakpoint,
                width: size.width,
              );
              if (composerOpen) return;
              if (current.overlay == R9Overlay.search) {
                notifier.closeOverlay();
              } else {
                ref.read(r9SearchProvider.notifier).open(current.view);
                notifier.openOverlay(
                  R9Overlay.search,
                  pushCurrent: current.overlay != R9Overlay.none,
                );
              }
            },
          ),
          const R9AiEntryButton(desktop: true),
          if (!narrow) ...[
            Text(r9Clock(now), style: R9Type.meta.copyWith(color: ds.ink2)),
            const SizedBox(width: 10),
          ],
          _SyncStatusPill(
            label: syncLabel,
            tooltip: '${r9s.accountAndSync} · $syncLabel',
            tone: syncTone,
            needsAttention: syncNeedsAttention,
            active: syncActive,
            maxWidth: narrow ? 120 : 180,
            onTap: () => ref.read(r9WorkspaceProvider.notifier).openOverlay(
              R9Overlay.settings,
              settingsSection: R9SettingsSection.account.name,
            ),
          ),
          const SizedBox(width: 8),
          R9IconButton(
            key: const ValueKey('r9-settings-button'),
            icon: Icons.settings_outlined,
            size: 34,
            iconSize: 15,
            active: settingsActive,
            tooltip: r9s.settings,
            onPressed: () => ref
                .read(r9WorkspaceProvider.notifier)
                .openOverlay(R9Overlay.settings),
          ),
          const SizedBox(width: 2),
          R9IconButton(
            icon: context.r9Dark
                ? Icons.light_mode_outlined
                : Icons.dark_mode_outlined,
            size: 34,
            iconSize: 14,
            tooltip: r9s.toggleTheme,
            onPressed: () {
              final notifier = ref.read(themeModeProvider.notifier);
              notifier.setThemeMode(
                context.r9Dark ? ThemeMode.light : ThemeMode.dark,
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _dock(BuildContext context, WidgetRef ref, R9View view) {
    final ds = context.r9;
    final order = ref.watch(r9WorkspaceProvider).dockOrder;
    final width = MediaQuery.sizeOf(context).width / order.length;
    (String, IconData) meta(R9View target) => switch (target) {
      R9View.today => (r9s.today, Icons.wb_sunny_outlined),
      R9View.todo => (r9s.todo, R9Icons.todo),
      R9View.calendar => (r9s.calendar, Icons.calendar_today_outlined),
      R9View.me => (r9s.me, Icons.person_outline),
    };
    return Container(
      height: R9Size.dockHeight + MediaQuery.paddingOf(context).bottom,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: ds.bg,
        border: Border(top: BorderSide(color: ds.line)),
      ),
      child: ReorderableListView.builder(
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        itemCount: order.length,
        onReorderItem: (oldIndex, newIndex) {
          ref
              .read(r9WorkspaceProvider.notifier)
              .reorderDock(oldIndex, newIndex);
        },
        itemBuilder: (context, index) {
          final target = order[index];
          final (label, icon) = meta(target);
          return ReorderableDelayedDragStartListener(
            key: ValueKey('r9-dock-${target.name}'),
            index: index,
            child: SizedBox(
              width: width,
              child: InkWell(
                onTap: () =>
                    ref.read(r9WorkspaceProvider.notifier).setView(target),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 19,
                      color: view == target ? ds.ink : ds.muted,
                    ),
                    const SizedBox(height: 3),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        style: R9Type.dockLabel.copyWith(
                          color: view == target ? ds.ink : ds.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final workspace = ref.read(r9WorkspaceProvider);
    final notifier = ref.read(r9WorkspaceProvider.notifier);
    final hardware = HardwareKeyboard.instance;
    final size = MediaQuery.sizeOf(context);
    final desktop = size.width >= R9Size.desktopBreakpoint;
    // An auxiliary surface (Settings / Account / AI / Search) is not a
    // workspace: N/E there would create a draft the user cannot see.
    final auxSurface = workspace.overlay != R9Overlay.none;
    final draft = ref.read(r9ComposerProvider);
    final composerOpen = _isComposerVisible(
      workspace,
      draft,
      ref.read(r9ComposerOpenProvider),
      desktop: desktop,
      width: size.width,
    );
    final action = matchShellShortcut(
      ref.read(shortcutBindingsProvider),
      event,
      hardware,
      desktop: desktop,
      typing: isEditingFocusActive(),
      composerOpen: composerOpen,
      auxSurface: auxSurface,
      hasDetail: workspace.hasDetail,
      onMe: workspace.view == R9View.me,
    );
    switch (action) {
      case ShortcutAction.search:
        // An open composer owns the keyboard; opening Search underneath it
        // would create a hidden interactive layer. From any other auxiliary
        // overlay, push the current overlay so Esc returns right where the
        // user was.
        if (composerOpen) return KeyEventResult.handled;
        if (workspace.overlay == R9Overlay.search) {
          notifier.closeOverlay();
        } else {
          ref.read(r9SearchProvider.notifier).open(workspace.view);
          notifier.openOverlay(
            R9Overlay.search,
            pushCurrent: auxSurface,
          );
        }
        return KeyEventResult.handled;
      case ShortcutAction.close:
        // Match system back precedence: composer → overlay → detail →
        // view history (and restore Search when composer opened from Search).
        _handleBack();
        return KeyEventResult.handled;
      case ShortcutAction.newTodo:
        // N creates what the visible workspace creates: an event on Calendar,
        // a to-do everywhere else.
        final origin = workspace.view;
        openR9Composer(
          ref,
          R9ComposerSeed(
            kind: origin == R9View.calendar
                ? R9ComposerKind.event
                : R9ComposerKind.todo,
            origin: r9ComposerOriginFor(origin),
            date: origin == R9View.calendar
                ? workspace.browseDate
                : r9Day(ref.read(r9ClockProvider)),
            fresh: true,
          ),
        );
        return KeyEventResult.handled;
      case ShortcutAction.newEvent:
        // E is a desktop-only event shortcut (the prototype returns early on
        // mobile, where the composer is a sheet the user opens deliberately).
        openR9Composer(
          ref,
          R9ComposerSeed(
            kind: R9ComposerKind.event,
            origin: R9ComposerOrigin.calendar,
            date: workspace.browseDate,
            fresh: true,
          ),
        );
        return KeyEventResult.handled;
      case null:
        return KeyEventResult.ignored;
    }
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: R9Size.topBarHeight,
        padding: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? ds.ink : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        alignment: Alignment.center,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11),
          child: Text(
            label,
            style: R9Type.meta.copyWith(
              fontSize: 13.5,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? ds.ink : ds.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchButton extends ConsumerWidget {
  const _SearchButton({required this.onTap, this.active = false});

  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final binding = ref.watch(
      shortcutBindingsProvider.select(
        (bindings) => bindings[ShortcutAction.search]!,
      ),
    );
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        color: active ? ds.primarySoft : ds.surface,
        borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
        child: InkWell(
          onTap: onTap,
          hoverColor: active ? ds.primarySoft : ds.surface2,
          borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              border: Border.all(color: active ? ds.primary : ds.line),
              borderRadius: BorderRadius.circular(ds.r(R9Size.r4)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.search,
                  size: 12,
                  color: active ? ds.primary : ds.muted,
                ),
                const SizedBox(width: 7),
                Text(
                  r9s.search,
                  style: R9Type.meta.copyWith(
                    color: active ? ds.primary : ds.muted,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: active
                          ? ds.primary.withValues(alpha: 0.4)
                          : ds.line,
                    ),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    shortcutBadgeLabel(binding),
                    style: R9Type.micro.copyWith(
                      fontSize: 9.5,
                      color: active ? ds.primary : ds.faint,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncStatusPill extends StatelessWidget {
  const _SyncStatusPill({
    required this.label,
    required this.tooltip,
    required this.tone,
    required this.needsAttention,
    required this.active,
    required this.maxWidth,
    required this.onTap,
  });

  final String label;
  final String tooltip;
  final Color tone;
  final bool needsAttention;
  final bool active;
  final double maxWidth;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.r9;
    final borderColor = active
        ? ds.primary
        : (needsAttention ? ds.danger.withValues(alpha: 0.5) : ds.line);
    final bgColor = active ? ds.primarySoft : ds.surface;
    final textColor = active
        ? ds.primary
        : (needsAttention ? ds.danger : ds.muted);
    return Semantics(
      button: true,
      selected: active,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            key: const ValueKey('r9-sync-pill'),
            onTap: onTap,
            hoverColor: active ? ds.primarySoft : ds.surface2,
            borderRadius: BorderRadius.circular(999),
            child: Container(
              height: 30,
              constraints: BoxConstraints(maxWidth: maxWidth),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                border: Border.all(color: borderColor),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: tone,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: R9Type.meta.copyWith(color: textColor),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBarTabs extends ConsumerWidget {
  const _TopBarTabs({required this.activeWorkspace});

  final bool activeWorkspace;

  static const List<R9View> _visible = [
    R9View.today,
    R9View.todo,
    R9View.calendar,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ds = context.r9;
    final workspace = ref.watch(r9WorkspaceProvider);
    final order = [
      for (final view in workspace.dockOrder)
        if (view != R9View.me) view,
    ];
    String label(R9View view) => switch (view) {
      R9View.today => r9s.today,
      R9View.todo => r9s.todo,
      R9View.calendar => r9s.calendar,
      R9View.me => r9s.me,
    };
    return ReorderableListView.builder(
      shrinkWrap: true,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      buildDefaultDragHandles: false,
      itemCount: order.length,
      onReorderItem: (oldIndex, newIndex) => ref
          .read(r9WorkspaceProvider.notifier)
          .reorderTabs(_visible, oldIndex, newIndex),
      proxyDecorator: (child, index, animation) =>
          Material(color: ds.bg, child: child),
      itemBuilder: (context, index) {
        final target = order[index];
        return ReorderableDragStartListener(
          key: ValueKey('r9-top-tab-${target.name}'),
          index: index,
          child: MouseRegion(
            cursor: SystemMouseCursors.grab,
            child: _NavButton(
              label: label(target),
              active: activeWorkspace && workspace.view == target,
              onTap: () =>
                  ref.read(r9WorkspaceProvider.notifier).setView(target),
            ),
          ),
        );
      },
    );
  }
}

/// Parses a deep-link instant. Old links and widgets send either ISO text or
/// epoch milliseconds; a malformed value stays null instead of becoming 1970.
DateTime? _r9ParseInstant(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final iso = DateTime.tryParse(raw);
  if (iso != null) return iso;
  final millis = int.tryParse(raw);
  return millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);
}
