import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

import '../../core/security/notification_masking.dart';
import '../../core/utils/platform_target.dart';
import '../../data/local/database/app_database.dart';
import '../../data/local/database/connect_flutter.dart';
import '../../domain/providers/locale_provider.dart' show resolveAppLocale;
import '../../l10n/app_localizations.dart';
import 'notification_gateway.dart';

export 'notification_gateway.dart';

/// Entry point for a notification action tapped while the app is suspended or
/// terminated. iOS runs this in a headless engine (a separate isolate), so the
/// function must stay top-level and keep the entry-point annotation; without
/// it the tree shaker removes the callback the native side looks up.
@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {
  // The headless engine outlives the action, so the async work is safe; a
  // failure still must not surface as an unhandled isolate error.
  unawaited(
    NotificationService.handleBackgroundResponse(response).catchError((
      Object error,
    ) {
      debugPrint('notification: background action failed: $error');
    }),
  );
}

/// What the background action learned from the current database.
///
/// [allowed] is false only when the reminder or its parent no longer exists or
/// no longer matches the notification. A failed read keeps the action allowed
/// with no title: the next foreground reconcile validates it again.
final class BackgroundParent {
  const BackgroundParent({required this.allowed, this.title});

  final bool allowed;
  final String? title;
}

/// A Snooze the background isolate intends to schedule.
final class BackgroundSnooze {
  const BackgroundSnooze({
    required this.id,
    required this.fireAt,
    required this.title,
    required this.body,
    required this.payload,
  });

  final int id;
  final DateTime fireAt;
  final String title;
  final String body;
  final NotificationPayload payload;
}

/// Action label shown on the Linux notification's default "click" action.
/// Derived from the localized "Open DaySpark to update" label so the Linux
/// shell does not hardcode English while the rest of the UI follows the app
/// language; falls back to 'Open' when no translation is available.
String linuxDefaultActionName(AppLocalizations l) {
  final prefix = l.widgetOpenToUpdate.split(' ').first.trim();
  return prefix.isEmpty ? 'Open' : prefix;
}

/// Schedules local notifications for event/todo reminders.
class NotificationService implements NotificationGateway {
  static final NotificationService _instance = NotificationService._();
  factory NotificationService() => _instance;
  NotificationService._();

  static bool _tzReady = false;

  static const String reminderChannelId = 'calendar_todo_reminders';

  static const MethodChannel _androidNotificationsChannel = MethodChannel(
    'com.dayspark.app/notifications',
  );

  /// Re-reads the device timezone. The app pins `tz.local` once at startup, but
  /// a device that travels or changes its timezone must re-plan wall-clock
  /// reminders against the new zone; a permanently pinned zone silently keeps
  /// scheduling at the old offset (G08).
  static Future<void> refreshLocalTimeZone() async {
    if (kIsWeb) return;
    if (!tz.timeZoneDatabase.isInitialized) {
      tz.initializeTimeZones();
    }
    try {
      final info = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(info.identifier));
      _tzReady = true;
    } catch (e) {
      debugPrint('notification: timezone resolve failed: $e');
    }
  }

  /// Initializes the timezone database and pins tz.local to the device
  /// location. initializeDatabase resets local to UTC, so this must run once
  /// after database load and before any zonedSchedule call.
  static Future<void> ensureTimeZoneInitialized() async {
    if (_tzReady) return;
    await refreshLocalTimeZone();
  }

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;

    await ensureTimeZoneInitialized();
    final l = await _backgroundStrings();

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    final iosSettings = DarwinInitializationSettings(
      // Permission is requested after initialize completes. Passing true here
      // makes the plugin await the system prompt inside initialize(), which
      // blocks scheduling and pending-list queries while the prompt is open
      // (and can hang forever when no user can answer, such as CI).
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
      // §20.1: Open / Mark Complete / Snooze on iOS and macOS too, not only
      // Android. The identifiers match the action handler below.
      notificationCategories: <DarwinNotificationCategory>[
        DarwinNotificationCategory(
          'calendar_todo_reminders',
          actions: <DarwinNotificationAction>[
            DarwinNotificationAction.plain(
              NotificationActions.markComplete,
              l.markComplete,
              options: <DarwinNotificationActionOption>{
                DarwinNotificationActionOption.foreground,
              },
            ),
            DarwinNotificationAction.plain(
              NotificationActions.snooze,
              l.snoozeOneHour,
            ),
          ],
        ),
        DarwinNotificationCategory(
          'calendar_event_reminders',
          actions: <DarwinNotificationAction>[
            DarwinNotificationAction.plain(
              NotificationActions.snooze,
              l.snoozeOneHour,
            ),
          ],
        ),
      ],
    );

    final linuxSettings = LinuxInitializationSettings(
      defaultActionName: linuxDefaultActionName(l),
    );

    // Unpackaged Windows apps register this AUMID under HKCU; the GUID is the
    // activation CLSID the plugin registers (no braces — the plugin validates
    // the dashed form and crashes natively on a malformed value).
    const windowsSettings = WindowsInitializationSettings(
      appName: 'DaySpark',
      appUserModelId: 'com.dayspark.app',
      guid: 'A1B2C3D4-E5F6-7890-ABCD-EF1234567890',
    );

    final settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
      macOS: iosSettings,
      linux: linuxSettings,
      windows: windowsSettings,
    );

    await _plugin.initialize(
      settings: settings,
      onDidReceiveNotificationResponse: _handleResponse,
      // Non-foreground actions (Snooze) are delivered to a headless isolate on
      // iOS; without this callback the system would wake the app, find no
      // entry point and drop the action.
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );

    // §20.1: a notification that launched the app is not delivered to the
    // callback above — the plugin only reports it here, and only once. Keep
    // it until the UI has attached its handlers; otherwise a cold start
    // silently drops the tap that started the app.
    try {
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true &&
          launch?.notificationResponse != null) {
        _pendingLaunch = launch!.notificationResponse;
        _flushPendingLaunch();
      }
    } catch (error) {
      debugPrint('notification: launch details failed: $error');
    }

    if (isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      // Permission is requested only after the user sees the rationale in
      // Settings (R11): a startup prompt without context gets denied once and
      // cannot be asked again on Android 13+.
      // Create notification channel with action support
      await android?.createNotificationChannel(
        AndroidNotificationChannel(
          reminderChannelId,
          l.reminders,
          description: l.reminderChannelDescription,
          importance: Importance.high,
        ),
      );
    }

    _initialized = true;
    // Apple platforms also wait for the Settings rationale before prompting;
    // init() never shows a permission dialog on its own.
  }

  NotificationResponse? _pendingLaunch;

  void Function(int parentId, String parentType, {String? occurrenceId})?
  _onNotificationTapped;
  void Function(
    String actionId,
    int parentId,
    String parentType,
    int? reminderId, {
    String? occurrenceId,
  })?
  _onNotificationAction;

  set onNotificationTapped(
    void Function(int parentId, String parentType, {String? occurrenceId})?
    handler,
  ) {
    _onNotificationTapped = handler;
    _flushPendingLaunch();
  }

  set onNotificationAction(
    void Function(
      String actionId,
      int parentId,
      String parentType,
      int? reminderId, {
      String? occurrenceId,
    })?
    handler,
  ) {
    _onNotificationAction = handler;
    _flushPendingLaunch();
  }

  /// Hands the launch tap to whichever handler it needs, then forgets it so a
  /// later handler swap cannot replay the same open.
  void _flushPendingLaunch() {
    final response = _pendingLaunch;
    if (response == null) return;
    final decoded = _decodeResponse(response);
    final isAction =
        decoded?.actionId == NotificationActions.markComplete ||
        decoded?.actionId == NotificationActions.snooze;
    if (isAction
        ? _onNotificationAction == null
        : _onNotificationTapped == null) {
      return;
    }
    _pendingLaunch = null;
    _handleResponse(response);
  }

  /// Decodes a platform response into one action id plus the reminder payload.
  ///
  /// Windows delivers an action button's XML `arguments` as both `actionId`
  /// and `payload`, and never the toast's `launch` payload. Actions therefore
  /// embed `"<action>|<payload json>"`; a plain body tap carries the bare JSON
  /// and is treated as an open.
  static ({String actionId, NotificationPayload payload})? _decodeResponse(
    NotificationResponse response,
  ) {
    final rawPayload = response.payload;
    if (rawPayload == null) return null;
    var actionId = response.actionId ?? '';
    var payloadText = rawPayload;
    final separator = rawPayload.indexOf('|');
    if (separator > 0) {
      final prefix = rawPayload.substring(0, separator);
      if (prefix == NotificationActions.markComplete ||
          prefix == NotificationActions.snooze) {
        actionId = prefix;
        payloadText = rawPayload.substring(separator + 1);
      }
    }
    final parsed = NotificationPayload.tryParse(payloadText);
    if (parsed == null) return null;
    return (actionId: actionId, payload: parsed);
  }

  void _handleResponse(NotificationResponse response) {
    final decoded = _decodeResponse(response);
    if (decoded == null) return;
    final actionId = decoded.actionId;
    final isAction =
        actionId == NotificationActions.markComplete ||
        actionId == NotificationActions.snooze;
    // The shell wires its handlers after the first frame. A cold-start tap
    // (Windows COM activation, or a launch tap that arrives after init())
    // can be delivered before that; keep it until a handler exists instead of
    // dropping the tap that started the app.
    if (isAction
        ? _onNotificationAction == null
        : _onNotificationTapped == null) {
      _pendingLaunch = response;
      return;
    }
    final parsed = decoded.payload;

    if (actionId == NotificationActions.markComplete) {
      _onNotificationAction?.call(
        NotificationActions.markComplete,
        parsed.parentId,
        parsed.parentType,
        parsed.reminderId,
        occurrenceId: parsed.occurrenceId,
      );
    } else if (actionId == NotificationActions.snooze) {
      _onNotificationAction?.call(
        NotificationActions.snooze,
        parsed.parentId,
        parsed.parentType,
        parsed.reminderId,
        occurrenceId: parsed.occurrenceId,
      );
    } else {
      _onNotificationTapped?.call(
        parsed.parentId,
        parsed.parentType,
        occurrenceId: parsed.occurrenceId,
      );
    }
  }

  /// Test seam: routes a notification response through the same decoding and
  /// callback path the plugin uses.
  @visibleForTesting
  void handleResponseForTest(NotificationResponse response) =>
      _handleResponse(response);

  /// Handles an action delivered to the headless isolate.
  ///
  /// The headless engine may run while the app is suspended or terminated, so
  /// this path cannot touch Riverpod, the UI or the live database provider. It
  /// validates the reminder with a short-lived connection, then schedules the
  /// Snooze on its own slot. Validation is best-effort: a failed read must not
  /// swallow the user's action, and the next foreground reconcile cancels a
  /// Snooze whose occurrence is no longer valid.
  ///
  /// [resolveParent] and [deliver] exist so tests can exercise the action
  /// routing without a platform or a real database.
  static Future<void> handleBackgroundResponse(
    NotificationResponse response, {
    DateTime Function() clock = DateTime.now,
    Future<BackgroundParent> Function(NotificationPayload payload)?
    resolveParent,
    Future<void> Function(BackgroundSnooze snooze)? deliver,
  }) async {
    final decoded = _decodeResponse(response);
    if (decoded?.actionId != NotificationActions.snooze) return;
    final payload = decoded?.payload;
    final reminderId = payload?.reminderId;
    if (payload == null || reminderId == null) return;
    if (reminderId <= 0 || reminderId > kMaxReminderId) return;

    final parent = await (resolveParent ?? _readBackgroundParent)(payload);
    if (!parent.allowed) return;

    final fireAt = clock().add(const Duration(hours: 1));
    final strings = await _backgroundStrings();
    final masking = const NotificationMasking();
    final masked = await masking.isActive();
    final locale = await resolveAppLocale();
    final rawTitle =
        parent.title ??
        (payload.parentType == 'event'
            ? strings.eventReminder
            : strings.todoReminder);
    final snooze = BackgroundSnooze(
      id: snoozeSlotId(reminderId),
      fireAt: fireAt,
      title: masking.title(rawTitle, active: masked, locale: locale),
      body: masking.body(
        strings.snoozedReminder,
        active: masked,
        locale: locale,
      ),
      payload: NotificationPayload(
        parentType: payload.parentType,
        parentId: payload.parentId,
        reminderId: reminderId,
        occurrenceId: payload.occurrenceId,
        kind: NotificationKind.snooze,
        fireAt: fireAt,
      ),
    );

    if (deliver != null) {
      await deliver(snooze);
      return;
    }
    await NotificationService().snooze(
      id: snooze.id,
      title: snooze.title,
      body: snooze.body,
      scheduledTime: snooze.fireAt,
      payload: snooze.payload.encode(),
    );
  }

  static Future<BackgroundParent> _readBackgroundParent(
    NotificationPayload payload,
  ) async {
    AppDatabase? db;
    try {
      db = AppDatabase.forExecutor(openFlutterDatabase());
      final reminderId = payload.reminderId;
      if (reminderId == null) return const BackgroundParent(allowed: false);
      final reminder = await (db.select(
        db.reminders,
      )..where((row) => row.id.equals(reminderId))).getSingleOrNull();
      if (reminder == null ||
          reminder.parentType != payload.parentType ||
          reminder.parentId != payload.parentId) {
        return const BackgroundParent(allowed: false);
      }
      if (payload.parentType == 'event') {
        final event = await (db.select(
          db.events,
        )..where((row) => row.id.equals(payload.parentId))).getSingleOrNull();
        if (event == null || event.deletedAt != null) {
          return const BackgroundParent(allowed: false);
        }
        return BackgroundParent(allowed: true, title: event.summary);
      }
      final todo = await (db.select(
        db.todos,
      )..where((row) => row.id.equals(payload.parentId))).getSingleOrNull();
      if (todo == null || todo.deletedAt != null) {
        return const BackgroundParent(allowed: false);
      }
      return BackgroundParent(allowed: true, title: todo.summary);
    } catch (error) {
      debugPrint('notification: background parent lookup failed: $error');
      return const BackgroundParent(allowed: true);
    } finally {
      try {
        await db?.close();
      } catch (error) {
        debugPrint('notification: background database close failed: $error');
      }
    }
  }

  static Future<AppLocalizations> _backgroundStrings() async {
    try {
      return await AppLocalizations.delegate.load(await resolveAppLocale());
    } catch (error) {
      debugPrint('notification: background strings failed: $error');
      return AppLocalizations.delegate.load(const Locale('en'));
    }
  }

  /// Whether exact alarms may currently be scheduled (Android 12+ gate).
  @override
  Future<bool> canScheduleExactAlarms() async {
    if (!isAndroid) return true;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.canScheduleExactNotifications() ?? false;
  }

  /// Whether the Android reminder notification channel is enabled
  /// (`importance != Importance.none`). Returns null on other platforms or
  /// when the OS does not expose channel status.
  Future<bool?> isReminderChannelEnabled() async {
    if (!isAndroid) return null;
    if (!_initialized) await init();
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final channels = await android?.getNotificationChannels();
      if (channels == null) return null;
      for (final channel in channels) {
        if (channel.id == reminderChannelId) {
          return channel.importance != Importance.none;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Asks for notification permission. On macOS and iOS the ask is a single
  /// system prompt, and a user who dismissed it needs a way back to it.
  @override
  Future<void> requestPermission() async {
    if (!_initialized) await init();
    if (isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (isMacOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    } else if (isAndroid) {
      // Android 13+ shows the runtime POST_NOTIFICATIONS prompt here. Older
      // versions no-op; the status row re-reads the real OS answer.
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }
  }

  /// The real, current authorization answer from the platform.
  ///
  /// The settings page used to remember "this page called requestPermission()"
  /// and print that as if it were the system state. A user who denied the
  /// prompt, or enabled notifications in System Settings without visiting the
  /// app, saw a stale label. Ask the OS each time instead.
  @override
  Future<R9NotificationPermission> notificationPermission() async {
    if (!_initialized) await init();
    if (isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final enabled = await android?.areNotificationsEnabled();
      return enabled == null
          ? R9NotificationPermission.unsupported
          : enabled
          ? R9NotificationPermission.granted
          : R9NotificationPermission.notGranted;
    }
    if (isIOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options == null
          ? R9NotificationPermission.unsupported
          : options.isEnabled
          ? R9NotificationPermission.granted
          : R9NotificationPermission.notGranted;
    }
    if (isMacOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options == null
          ? R9NotificationPermission.unsupported
          : options.isEnabled
          ? R9NotificationPermission.granted
          : R9NotificationPermission.notGranted;
    }
    if (isWindows) {
      // Windows has no app-facing permission prompt for unpackaged apps;
      // delivery is managed in the system notification settings. The plugin
      // exposes no per-app enabled check, so report the honest category
      // instead of claiming granted or denied.
      return R9NotificationPermission.systemManaged;
    }
    // Linux and Web cannot deliver a scheduled local notification at all.
    // Reporting `systemManaged` here would claim delivery that does not exist.
    return R9NotificationPermission.unsupported;
  }

  /// Opens the system screen that grants the exact-alarm permission.
  @override
  Future<void> requestExactAlarmsPermission() async {
    if (!isAndroid) return;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await android?.requestExactAlarmsPermission();
  }

  /// Schedule a reminder from the Reminders table.
  ///
  /// Kept for the write-driven seam. The reconciler schedules through
  /// [scheduleNotification], which carries a versioned payload with `fireAt`
  /// and the kind of delivery; this entry point only forwards a series slot.
  @override
  Future<void> scheduleFromReminder(
    Reminder reminder, {
    required String eventReminderTitle,
    required String todoReminderTitle,
    required String eventReminderBody,
    required String todoReminderBody,
    String? occurrenceId,
  }) async {
    if (!supportsScheduling) return;
    if (!_initialized) await init();
    final isEvent = reminder.parentType == 'event';
    await _scheduleNotification(
      id: seriesSlotId(reminder.id, 0),
      title: isEvent ? eventReminderTitle : todoReminderTitle,
      body: isEvent ? eventReminderBody : todoReminderBody,
      scheduledTime: reminder.triggerTime,
      payload: NotificationPayload(
        parentType: reminder.parentType,
        parentId: reminder.parentId,
        reminderId: reminder.id,
        occurrenceId: occurrenceId,
        kind: NotificationKind.series,
        fireAt: reminder.triggerTime,
      ).encode(),
    );
  }

  /// Cancel a scheduled notification by id.
  @override
  Future<void> cancel(int id) async {
    await _plugin.cancel(id: id);
  }

  /// Linux has no scheduler and Web has no plugin implementation. Windows
  /// uses the upstream WinRT scheduled-toast backend restored in R10.
  @override
  bool get supportsScheduling =>
      !kIsWeb && (isAndroid || isIOS || isMacOS || isWindows);

  /// The Windows backend reports only the ids of scheduled toasts; payloads
  /// and titles are not read back from WinRT.
  @override
  bool get pendingPayloadsSupported => supportsScheduling && !isWindows;

  @override
  int get notificationBudget =>
      supportsScheduling ? platformNotificationBudget() : 0;

  /// Filters FLN's cached pending requests against Android's live
  /// [PendingIntent] table. Returns null when the check is unavailable (e.g.
  /// headless isolate or channel failure), in which case callers keep the
  /// plugin's reported list.
  @visibleForTesting
  static Future<Set<int>?> queryAndroidLivePendingIds(
    List<int> ids, {
    MethodChannel? channel,
  }) async {
    if (ids.isEmpty) return const <int>{};
    try {
      final result = await (channel ?? _androidNotificationsChannel)
          .invokeListMethod<int>('livePendingIds', <String, Object>{
            'ids': ids,
          });
      if (result == null) return null;
      return result.toSet();
    } on MissingPluginException {
      return null;
    } catch (error) {
      debugPrint('notification: livePendingIds check failed: $error');
      return null;
    }
  }

  /// Intersects [pending] with [liveIds] when non-null.
  @visibleForTesting
  static List<PendingNotification> filterPendingByLiveIds(
    List<PendingNotification> pending,
    Set<int>? liveIds,
  ) {
    if (liveIds == null) return pending;
    return <PendingNotification>[
      for (final item in pending)
        if (liveIds.contains(item.id)) item,
    ];
  }

  @override
  Future<List<PendingNotification>> pendingNotifications() async {
    if (!supportsScheduling) return const <PendingNotification>[];
    if (!_initialized) await init();
    final pending = await _plugin.pendingNotificationRequests();
    final mapped = <PendingNotification>[
      for (final request in pending)
        PendingNotification(
          id: request.id,
          title: request.title ?? '',
          body: request.body ?? '',
          payload: request.payload == null
              ? null
              : NotificationPayload.tryParse(request.payload!),
        ),
    ];
    if (!isAndroid || mapped.isEmpty) return mapped;
    final liveIds = await queryAndroidLivePendingIds(<int>[
      for (final item in mapped) item.id,
    ]);
    return filterPendingByLiveIds(mapped, liveIds);
  }

  @override
  Future<void> scheduleNotification(ScheduledNotification notification) async {
    if (!supportsScheduling) return;
    if (!_initialized) await init();
    await _scheduleNotification(
      id: notification.id,
      title: notification.title,
      body: notification.body,
      scheduledTime: notification.fireAt,
      payload: notification.payload.encode(),
    );
  }

  /// Reschedule a simple reminder notification at a future time.
  @override
  Future<void> snooze({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    String? payload,
  }) async {
    if (!supportsScheduling) return;
    if (!_initialized) await init();
    final strings = await _backgroundStrings();
    final details = _notificationDetails(
      withActions: true,
      strings: strings,
      payload: payload,
    );

    final tzDateTime = tz.TZDateTime.from(scheduledTime, tz.local);
    if (tzDateTime.isBefore(tz.TZDateTime.now(tz.local))) return;
    // Snooze owns a separate slot (snoozeSlotId), so it cannot overwrite the
    // series occurrence and a later reconcile cannot overwrite it.
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: tzDateTime,
      notificationDetails: details,
      androidScheduleMode: await _scheduleMode(),
      title: title,
      body: body,
      payload: payload,
    );
  }

  Future<AndroidScheduleMode> _scheduleMode() async {
    final canExact = await canScheduleExactAlarms();
    return canExact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
  }

  /// One detail set for both first delivery and Snooze. Snooze used to omit
  /// Android's action buttons, so a snoozed reminder could no longer be
  /// completed or snoozed again.
  NotificationDetails _notificationDetails({
    required bool withActions,
    required AppLocalizations strings,
    String? payload,
  }) {
    // Events cannot be completed; only todos get the Mark Complete action.
    final canComplete =
        NotificationPayload.tryParse(payload ?? '')?.parentType != 'event';
    final encodedPayload = payload ?? '';
    final androidDetails = AndroidNotificationDetails(
      reminderChannelId,
      strings.reminders,
      channelDescription: strings.reminderChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      actions: withActions
          ? <AndroidNotificationAction>[
              if (canComplete)
                AndroidNotificationAction(
                  NotificationActions.markComplete,
                  strings.markComplete,
                  showsUserInterface: true,
                ),
              AndroidNotificationAction(
                NotificationActions.snooze,
                strings.snoozeOneHour,
                showsUserInterface: true,
              ),
            ]
          : null,
    );
    final iosDetails = DarwinNotificationDetails(
      interruptionLevel: InterruptionLevel.timeSensitive,
      categoryIdentifier: canComplete
          ? 'calendar_todo_reminders'
          : 'calendar_event_reminders',
    );
    final windowsDetails = WindowsNotificationDetails(
      actions: [
        if (canComplete)
          WindowsAction(
            content: strings.markComplete,
            arguments: '${NotificationActions.markComplete}|$encodedPayload',
          ),
        WindowsAction(
          content: strings.snoozeOneHour,
          arguments: '${NotificationActions.snooze}|$encodedPayload',
        ),
      ],
    );
    return NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
      macOS: iosDetails,
      windows: windowsDetails,
    );
  }

  Future<void> _scheduleNotification({
    required int id,
    required String title,
    required String body,
    required DateTime scheduledTime,
    String? payload,
  }) async {
    final strings = await _backgroundStrings();
    final details = _notificationDetails(
      withActions: true,
      strings: strings,
      payload: payload,
    );

    final tzDateTime = tz.TZDateTime.from(scheduledTime, tz.local);
    if (tzDateTime.isBefore(tz.TZDateTime.now(tz.local))) return;
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: tzDateTime,
      notificationDetails: details,
      androidScheduleMode: await _scheduleMode(),
      title: title,
      body: body,
      payload: payload,
    );
  }
}
