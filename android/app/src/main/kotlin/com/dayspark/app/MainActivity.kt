package com.dayspark.app

import android.Manifest
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.Settings
import android.view.WindowManager
import com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.Calendar
import java.util.TimeZone
import java.util.concurrent.Executors

// FlutterFragmentActivity (with an AppCompat theme) is required by local_auth,
// which shows the platform BiometricPrompt from a FragmentActivity.
class MainActivity : FlutterFragmentActivity() {
  private val CHANNEL = "com.dayspark.app/widget_commands"
  private val CALENDAR_CHANNEL = "com.dayspark.app/system_calendar"
  private val PRIVACY_CHANNEL = "com.dayspark.app/privacy"
  private val APP_SETTINGS_CHANNEL = "com.dayspark.app/app_settings"
  private val NOTIFICATIONS_CHANNEL = "com.dayspark.app/notifications"
  private val SHARE_CHANNEL = "com.dayspark.app/share"
  private val DEEP_LINK_CHANNEL = "com.dayspark.app/deep_link"
  private var shareChannel: MethodChannel? = null
  private var pendingSharedText: String? = null
  private var deepLinkChannel: MethodChannel? = null
  private var pendingDeepLinkUri: String? = null
  private var deepLinkListenerReady = false
  private val CALENDAR_PERMISSION_REQUEST = 4701
  private val CALENDAR_PREFS = "system_calendar"
  private val CALENDAR_REQUESTED_KEY = "requested"
  private val CALENDAR_WRITE_REQUESTED_KEY = "writeRequested"
  private val DEDICATED_ACCOUNT = "DaySpark"
  private val DEDICATED_NAME = "DaySpark"
  private val UTC = TimeZone.getTimeZone("UTC")
  private var pendingCalendarPermission: MethodChannel.Result? = null
  private var pendingCalendarWrite = false
  private val calendarExecutor = Executors.newSingleThreadExecutor()
  private val mainHandler = Handler(Looper.getMainLooper())

  // Route all dayspark:// ACTION_VIEW intents through DEEP_LINK_CHANNEL so
  // cold-kill relaunches (onCreate gets MAIN, onNewIntent gets VIEW before
  // Dart mounts the router) cannot drop the link or deliver it twice.
  override fun shouldHandleDeeplinking(): Boolean = false

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    pendingSharedText = extractSharedText(intent)
    deepLinkListenerReady = false
    extractDeepLinkUri(intent)?.let { pendingDeepLinkUri = it }

    deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEEP_LINK_CHANNEL).also { channel ->
      channel.setMethodCallHandler { call, result ->
        when (call.method) {
          "consumeInitialDeepLink" -> {
            deepLinkListenerReady = true
            val uri = pendingDeepLinkUri
            pendingDeepLinkUri = null
            result.success(uri)
          }
          else -> result.notImplemented()
        }
      }
    }

    shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL).also { channel ->
      channel.setMethodCallHandler { call, result ->
        when (call.method) {
          "consumeSharedText" -> {
            val text = pendingSharedText
            pendingSharedText = null
            result.success(text)
          }
          else -> result.notImplemented()
        }
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "getPendingCommands" -> {
          val commands = WidgetSnapshot.readPendingCommands(this)
          result.success(commands)
        }
        "ackCommand" -> {
          val commandId = call.argument<String>("commandId")
          if (commandId != null) {
            WidgetSnapshot.ackCommand(this, commandId)
            result.success(null)
          } else {
            result.error("INVALID_ARGUMENT", "commandId required", null)
          }
        }
        "hasWidgets" -> result.success(hasWidgetInstances())
        else -> result.notImplemented()
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PRIVACY_CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "setSecure" -> {
          val secure = call.argument<Boolean>("secure") ?: false
          mainHandler.post {
            if (secure) {
              window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            } else {
              window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            result.success(null)
          }
        }
        else -> result.notImplemented()
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_SETTINGS_CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "openNotificationSettings" -> result.success(openNotificationSettings())
        else -> result.notImplemented()
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATIONS_CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "livePendingIds" -> {
          val rawIds = call.argument<List<*>>("ids") ?: emptyList<Any>()
          val ids = rawIds.mapNotNull { (it as? Number)?.toInt() }
          result.success(livePendingIds(ids))
        }
        else -> result.notImplemented()
      }
    }

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "status" -> result.success(calendarStatus())
        "requestAccess" -> requestCalendarAccess(result, write = false)
        "writeStatus" -> result.success(calendarWriteStatus())
        "requestWriteAccess" -> requestCalendarAccess(result, write = true)
        "listCalendars" -> runCalendarTask(result) { readCalendars() }
        "listEvents" -> {
          val startMs = call.argument<Number>("startMs")?.toLong()
          val endMs = call.argument<Number>("endMs")?.toLong()
          if (startMs == null || endMs == null) {
            result.error("INVALID_ARGUMENT", "startMs and endMs required", null)
          } else {
            runCalendarTask(result) { readCalendarEvents(startMs, endMs) }
          }
        }
        "ensureDedicatedCalendar" -> {
          val color = call.argument<Number>("color")?.toInt() ?: 0xFF3F6F8F.toInt()
          val existingId = call.argument<String>("existingId")
          runCalendarTask(result, securityFallback = null, errorCode = "CALENDAR_WRITE_FAILED") {
            ensureDedicatedCalendar(color, existingId)
          }
        }
        "deleteDedicatedCalendar" -> {
          val calendarId = call.argument<String>("calendarId")
          if (calendarId == null) {
            result.error("INVALID_ARGUMENT", "calendarId required", null)
          } else {
            runCalendarTask(result, securityFallback = false, errorCode = "CALENDAR_WRITE_FAILED") {
              deleteDedicatedCalendar(calendarId)
            }
          }
        }
        "createEvent" -> {
          val calendarId = call.argument<String>("calendarId")
          val draft = parseEventDraft(call)
          if (calendarId == null || draft == null) {
            result.error("INVALID_ARGUMENT", "calendarId and event fields required", null)
          } else {
            runCalendarTask(result, securityFallback = null, errorCode = "CALENDAR_WRITE_FAILED") {
              createCalendarEvent(calendarId, draft)
            }
          }
        }
        "updateEvent" -> {
          val eventId = call.argument<String>("eventId")
          val calendarId = call.argument<String>("calendarId")
          val draft = parseEventDraft(call)
          if (eventId == null || calendarId == null || draft == null) {
            result.error("INVALID_ARGUMENT", "eventId, calendarId and event fields required", null)
          } else {
            runCalendarTask(result, securityFallback = null, errorCode = "CALENDAR_WRITE_FAILED") {
              updateCalendarEvent(eventId, calendarId, draft)
            }
          }
        }
        "deleteEvent" -> {
          val eventId = call.argument<String>("eventId")
          if (eventId == null) {
            result.error("INVALID_ARGUMENT", "eventId required", null)
          } else {
            runCalendarTask(result, securityFallback = false, errorCode = "CALENDAR_WRITE_FAILED") {
              deleteCalendarEvent(eventId)
            }
          }
        }
        "getEventsByIds" -> {
          val ids = call.argument<List<String>>("eventIds") ?: emptyList()
          runCalendarTask(result) { readCalendarEventsByIds(ids) }
        }
        "openInSystemCalendar" -> {
          val eventId = call.argument<String>("eventId") ?: ""
          runCalendarTask(result, securityFallback = false, errorCode = "CALENDAR_OPEN_FAILED") {
            openCalendarEvent(eventId)
          }
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun livePendingIds(ids: List<Int>): List<Int> {
    var flags = PendingIntent.FLAG_NO_CREATE
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
      flags = flags or PendingIntent.FLAG_IMMUTABLE
    }
    // Matches FlutterLocalNotificationsPlugin.getBroadcastPendingIntent
    // (requestCode = notification id, component = ScheduledNotificationReceiver,
    // FLAG_IMMUTABLE on API 23+). Extras are ignored by Intent.filterEquals.
    val intent = Intent(applicationContext, ScheduledNotificationReceiver::class.java)
    val live = ArrayList<Int>(ids.size)
    for (id in ids) {
      if (PendingIntent.getBroadcast(applicationContext, id, intent, flags) != null) {
        live.add(id)
      }
    }
    return live
  }

  private fun hasReadPermission(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
    return checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED
  }

  private fun hasWritePermission(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
    if (!hasReadPermission()) return false
    return checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED
  }

  private fun calendarStatus(): String {
    if (hasReadPermission()) return "granted"
    val prefs = getSharedPreferences(CALENDAR_PREFS, MODE_PRIVATE)
    return if (prefs.getBoolean(CALENDAR_REQUESTED_KEY, false)) "denied" else "notDetermined"
  }

  private fun calendarWriteStatus(): String {
    if (hasWritePermission()) return "granted"
    val prefs = getSharedPreferences(CALENDAR_PREFS, MODE_PRIVATE)
    val asked = prefs.getBoolean(CALENDAR_WRITE_REQUESTED_KEY, false) ||
      prefs.getBoolean(CALENDAR_REQUESTED_KEY, false)
    return if (asked) "denied" else "notDetermined"
  }

  private fun extractDeepLinkUri(intent: Intent?): String? {
    if (intent?.action != Intent.ACTION_VIEW) return null
    val uri = intent.data ?: return null
    if (uri.scheme != "dayspark") return null
    return uri.toString()
  }

  private fun extractSharedText(intent: Intent?): String? {
    if (intent?.action != Intent.ACTION_SEND) return null
    val type = intent.type ?: return null
    if (!type.startsWith("text/plain")) return null
    val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
    return if (text.isNullOrEmpty()) null else text
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    extractDeepLinkUri(intent)?.let { uri ->
      if (deepLinkListenerReady && deepLinkChannel != null) {
        deepLinkChannel?.invokeMethod("onDeepLink", uri)
      } else {
        pendingDeepLinkUri = uri
      }
    }
    val text = extractSharedText(intent) ?: return
    if (shareChannel != null) {
      shareChannel?.invokeMethod("onSharedText", text)
    } else {
      pendingSharedText = text
    }
  }

  override fun onDestroy() {
    deepLinkListenerReady = false
    deepLinkChannel = null
    super.onDestroy()
  }

  private fun openNotificationSettings(): Boolean {
    val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
        putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
      }
    } else {
      Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
    }.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    return try {
      startActivity(intent)
      true
    } catch (error: ActivityNotFoundException) {
      try {
        startActivity(
          Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        true
      } catch (fallback: ActivityNotFoundException) {
        false
      }
    }
  }

  private fun requestCalendarAccess(result: MethodChannel.Result, write: Boolean) {
    if (write && hasWritePermission()) {
      result.success("granted")
      return
    }
    if (!write && hasReadPermission()) {
      result.success("granted")
      return
    }
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
      result.success("denied")
      return
    }
    if (pendingCalendarPermission != null) {
      result.error("IN_PROGRESS", "Permission request already running", null)
      return
    }
    pendingCalendarPermission = result
    pendingCalendarWrite = write
    val permissions = if (write) {
      arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)
    } else {
      arrayOf(Manifest.permission.READ_CALENDAR)
    }
    requestPermissions(permissions, CALENDAR_PERMISSION_REQUEST)
  }

  override fun onRequestPermissionsResult(
    requestCode: Int,
    permissions: Array<out String>,
    grantResults: IntArray,
  ) {
    if (requestCode == CALENDAR_PERMISSION_REQUEST) {
      val write = pendingCalendarWrite
      getSharedPreferences(CALENDAR_PREFS, MODE_PRIVATE)
        .edit()
        .putBoolean(if (write) CALENDAR_WRITE_REQUESTED_KEY else CALENDAR_REQUESTED_KEY, true)
        .apply()
      val result = pendingCalendarPermission
      pendingCalendarPermission = null
      pendingCalendarWrite = false
      result?.success(if (write) calendarWriteStatus() else calendarStatus())
      return
    }
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
  }

  private fun runCalendarTask(
    result: MethodChannel.Result,
    securityFallback: Any? = emptyList<Map<String, Any?>>(),
    errorCode: String = "CALENDAR_READ_FAILED",
    task: () -> Any?,
  ) {
    calendarExecutor.execute {
      try {
        val value = task()
        mainHandler.post { result.success(value) }
      } catch (error: SecurityException) {
        mainHandler.post { result.success(securityFallback) }
      } catch (error: Exception) {
        mainHandler.post { result.error(errorCode, error.message, null) }
      }
    }
  }

  private fun calendarMapFromCursor(cursor: Cursor): Map<String, Any?> {
    val accountType = cursor.getString(4)
    return mapOf(
      "id" to cursor.getLong(0).toString(),
      "name" to (cursor.getString(1) ?: ""),
      "color" to if (cursor.isNull(2)) 0xFF5F7183.toInt() else cursor.getInt(2),
      "account" to cursor.getString(3),
      "accountType" to accountType,
      "local" to (accountType == CalendarContract.ACCOUNT_TYPE_LOCAL),
    )
  }

  private val calendarProjection = arrayOf(
    CalendarContract.Calendars._ID,
    CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
    CalendarContract.Calendars.CALENDAR_COLOR,
    CalendarContract.Calendars.ACCOUNT_NAME,
    CalendarContract.Calendars.ACCOUNT_TYPE,
  )

  private fun readCalendars(): List<Map<String, Any?>> {
    if (!hasReadPermission()) return emptyList()
    val calendars = mutableListOf<Map<String, Any?>>()
    contentResolver.query(
      CalendarContract.Calendars.CONTENT_URI,
      calendarProjection,
      null,
      null,
      "${CalendarContract.Calendars.CALENDAR_DISPLAY_NAME} ASC",
    )?.use { cursor ->
      while (cursor.moveToNext()) {
        calendars.add(calendarMapFromCursor(cursor))
      }
    }
    return calendars
  }

  private fun readCalendarById(calendarId: String): Map<String, Any?>? {
    val id = calendarId.toLongOrNull() ?: return null
    contentResolver.query(
      ContentUris.withAppendedId(CalendarContract.Calendars.CONTENT_URI, id),
      calendarProjection,
      null,
      null,
      null,
    )?.use { cursor ->
      if (cursor.moveToFirst()) return calendarMapFromCursor(cursor)
    }
    return null
  }

  private fun isDaySparkCalendarByNameAndAccount(calendarId: String): Boolean {
    val id = calendarId.toLongOrNull() ?: return false
    contentResolver.query(
      CalendarContract.Calendars.CONTENT_URI,
      calendarProjection,
      "${CalendarContract.Calendars._ID} = ? AND " +
        "${CalendarContract.Calendars.ACCOUNT_TYPE} = ? AND " +
        "${CalendarContract.Calendars.ACCOUNT_NAME} = ? AND " +
        "${CalendarContract.Calendars.CALENDAR_DISPLAY_NAME} = ?",
      arrayOf(
        id.toString(),
        CalendarContract.ACCOUNT_TYPE_LOCAL,
        DEDICATED_ACCOUNT,
        DEDICATED_NAME,
      ),
      null,
    )?.use { cursor ->
      return cursor.moveToFirst()
    }
    return false
  }

  private fun dedicatedCalendarUri(): Uri =
    CalendarContract.Calendars.CONTENT_URI.buildUpon()
      .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
      .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_NAME, DEDICATED_ACCOUNT)
      .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
      .build()

  private fun dedicatedCalendarItemUri(calendarId: Long): Uri =
    ContentUris.withAppendedId(CalendarContract.Calendars.CONTENT_URI, calendarId).buildUpon()
      .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
      .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_NAME, DEDICATED_ACCOUNT)
      .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
      .build()

  private fun ensureDedicatedCalendar(color: Int, existingId: String?): Map<String, Any?>? {
    if (!hasWritePermission()) return null
    if (existingId != null) {
      val existing = readCalendarById(existingId)
      if (existing != null && existing["local"] == true && existing["name"] == DEDICATED_NAME) {
        return existing
      }
    }
    // Reuse a previously created DaySpark local calendar if one exists.
    contentResolver.query(
      CalendarContract.Calendars.CONTENT_URI,
      calendarProjection,
      "${CalendarContract.Calendars.ACCOUNT_TYPE} = ? AND " +
        "${CalendarContract.Calendars.ACCOUNT_NAME} = ? AND " +
        "${CalendarContract.Calendars.CALENDAR_DISPLAY_NAME} = ?",
      arrayOf(CalendarContract.ACCOUNT_TYPE_LOCAL, DEDICATED_ACCOUNT, DEDICATED_NAME),
      "${CalendarContract.Calendars._ID} ASC",
    )?.use { cursor ->
      if (cursor.moveToFirst()) return calendarMapFromCursor(cursor)
    }
    // The dedicated calendar name is fixed: callers cannot create a
    // non-DaySpark local calendar through this channel.
    val dedicatedName = DEDICATED_NAME
    val values = ContentValues().apply {
      put(CalendarContract.Calendars.ACCOUNT_NAME, DEDICATED_ACCOUNT)
      put(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
      put(CalendarContract.Calendars.NAME, dedicatedName)
      put(CalendarContract.Calendars.CALENDAR_DISPLAY_NAME, dedicatedName)
      put(CalendarContract.Calendars.CALENDAR_COLOR, color)
      put(CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL, CalendarContract.Calendars.CAL_ACCESS_OWNER)
      put(CalendarContract.Calendars.OWNER_ACCOUNT, DEDICATED_ACCOUNT)
      put(CalendarContract.Calendars.VISIBLE, 1)
      put(CalendarContract.Calendars.SYNC_EVENTS, 1)
      put(CalendarContract.Calendars.CALENDAR_TIME_ZONE, TimeZone.getDefault().id)
    }
    val uri = try {
      contentResolver.insert(dedicatedCalendarUri(), values)
    } catch (error: Exception) {
      contentResolver.insert(CalendarContract.Calendars.CONTENT_URI, values)
    } ?: return null
    val id = ContentUris.parseId(uri)
    return readCalendarById(id.toString())
  }

  private fun deleteDedicatedCalendar(calendarId: String): Boolean {
    if (!hasWritePermission()) return false
    val id = calendarId.toLongOrNull() ?: return false
    if (!isDaySparkCalendarByNameAndAccount(calendarId)) return false
    val deleted = try {
      contentResolver.delete(dedicatedCalendarItemUri(id), null, null)
    } catch (error: Exception) {
      contentResolver.delete(ContentUris.withAppendedId(CalendarContract.Calendars.CONTENT_URI, id), null, null)
    }
    return deleted > 0
  }

  private fun localDateMsToUtcMidnight(localMs: Long): Long {
    val local = Calendar.getInstance().apply { timeInMillis = localMs }
    val utc = Calendar.getInstance(UTC).apply {
      clear()
      set(local.get(Calendar.YEAR), local.get(Calendar.MONTH), local.get(Calendar.DAY_OF_MONTH))
    }
    return utc.timeInMillis
  }

  private fun utcMidnightToLocalDateMs(utcMs: Long): Long {
    val utc = Calendar.getInstance(UTC).apply { timeInMillis = utcMs }
    val local = Calendar.getInstance().apply {
      clear()
      set(utc.get(Calendar.YEAR), utc.get(Calendar.MONTH), utc.get(Calendar.DAY_OF_MONTH))
    }
    return local.timeInMillis
  }

  private data class EventDraft(
    val title: String,
    val startMs: Long,
    val endMs: Long,
    val allDay: Boolean,
    val location: String?,
    val notes: String?,
  )

  private fun parseEventDraft(call: io.flutter.plugin.common.MethodCall): EventDraft? {
    val title = call.argument<String>("title")
    val startMs = call.argument<Number>("startMs")?.toLong()
    val endMs = call.argument<Number>("endMs")?.toLong()
    if (title == null || startMs == null || endMs == null) return null
    return EventDraft(
      title = title,
      startMs = startMs,
      endMs = endMs,
      allDay = call.argument<Boolean>("allDay") == true,
      location = call.argument<String>("location"),
      notes = call.argument<String>("notes"),
    )
  }

  private fun eventValues(draft: EventDraft): ContentValues? {
    val allDay = draft.allDay
    var start = if (allDay) localDateMsToUtcMidnight(draft.startMs) else draft.startMs
    var end = if (allDay) localDateMsToUtcMidnight(draft.endMs) else draft.endMs
    if (end <= start) {
      if (!allDay) return null
      end = start + 24 * 60 * 60 * 1000L
    }
    return ContentValues().apply {
      put(CalendarContract.Events.TITLE, draft.title)
      put(CalendarContract.Events.DESCRIPTION, draft.notes ?: "")
      put(CalendarContract.Events.EVENT_LOCATION, draft.location ?: "")
      put(CalendarContract.Events.DTSTART, start)
      put(CalendarContract.Events.DTEND, end)
      put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
      put(CalendarContract.Events.EVENT_TIMEZONE, if (allDay) "UTC" else TimeZone.getDefault().id)
      put(CalendarContract.Events.HAS_ALARM, 0)
    }
  }

  private val eventProjection = arrayOf(
    CalendarContract.Events._ID,
    CalendarContract.Events.CALENDAR_ID,
    CalendarContract.Events.TITLE,
    CalendarContract.Events.DTSTART,
    CalendarContract.Events.DTEND,
    CalendarContract.Events.ALL_DAY,
    CalendarContract.Events.EVENT_LOCATION,
    CalendarContract.Events.DESCRIPTION,
  )

  private fun eventMapFromCursor(cursor: Cursor): Map<String, Any?> {
    val id = cursor.getLong(0)
    val allDay = cursor.getInt(5) != 0
    val rawStart = cursor.getLong(3)
    val rawEnd = cursor.getLong(4)
    val start = if (allDay) utcMidnightToLocalDateMs(rawStart) else rawStart
    val end = if (allDay) utcMidnightToLocalDateMs(rawEnd) else rawEnd
    val location = cursor.getString(6)
    val notes = cursor.getString(7)
    return mapOf(
      "id" to "$id:$start",
      "eventId" to id.toString(),
      "calendarId" to cursor.getLong(1).toString(),
      "title" to (cursor.getString(2) ?: ""),
      "startMs" to start,
      "endMs" to end,
      "allDay" to allDay,
      "location" to location,
      "notes" to notes,
    )
  }

  private fun readEventById(eventId: String): Map<String, Any?>? {
    val id = eventId.toLongOrNull() ?: return null
    contentResolver.query(
      ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id),
      eventProjection,
      "${CalendarContract.Events.DELETED} = 0",
      null,
      null,
    )?.use { cursor ->
      if (cursor.moveToFirst()) return eventMapFromCursor(cursor)
    }
    return null
  }

  private fun createCalendarEvent(calendarId: String, draft: EventDraft): Map<String, Any?>? {
    if (!hasWritePermission()) return null
    val calId = calendarId.toLongOrNull() ?: return null
    if (!isDaySparkCalendarByNameAndAccount(calendarId)) return null
    val values = eventValues(draft) ?: return null
    values.put(CalendarContract.Events.CALENDAR_ID, calId)
    val uri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, values) ?: return null
    return readEventById(ContentUris.parseId(uri).toString())
  }

  private fun updateCalendarEvent(eventId: String, calendarId: String, draft: EventDraft): Map<String, Any?>? {
    if (!hasWritePermission()) return null
    val id = eventId.toLongOrNull() ?: return null
    val existing = readEventById(eventId) ?: return null
    if (existing["calendarId"] != calendarId) return null
    if (!isDaySparkCalendarByNameAndAccount(calendarId)) return null
    val values = eventValues(draft) ?: return null
    // Android 15's CalendarProvider2 rejects a selection on this single-row
    // item URI (verifyTransactionAllowed throws "Selection not permitted");
    // readEventById already proved the row is live and in the dedicated
    // calendar, so no selection is needed.
    val updated = contentResolver.update(
      ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id),
      values,
      null,
      null,
    )
    if (updated <= 0) return null
    return readEventById(eventId)
  }

  private fun deleteCalendarEvent(eventId: String): Boolean {
    if (!hasWritePermission()) return false
    val id = eventId.toLongOrNull() ?: return false
    val existing = readEventById(eventId) ?: return true
    val calendarId = existing["calendarId"] as? String ?: return false
    if (!isDaySparkCalendarByNameAndAccount(calendarId)) return false
    // Same CalendarProvider2 rule as updateCalendarEvent: a selection on the
    // item URI is rejected on Android 15. The checks above already limit the
    // delete to a live event inside the dedicated DaySpark calendar.
    val deleted = contentResolver.delete(
      ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id),
      null,
      null,
    )
    return deleted > 0
  }

  private fun readCalendarEventsByIds(ids: List<String>): List<Map<String, Any?>> {
    if (!hasReadPermission()) return emptyList()
    val numeric = ids.mapNotNull { it.toLongOrNull() }.distinct()
    if (numeric.isEmpty()) return emptyList()
    val placeholders = numeric.joinToString(",") { "?" }
    val events = mutableListOf<Map<String, Any?>>()
    contentResolver.query(
      CalendarContract.Events.CONTENT_URI,
      eventProjection,
      "${CalendarContract.Events._ID} IN ($placeholders) AND ${CalendarContract.Events.DELETED} = 0",
      numeric.map { it.toString() }.toTypedArray(),
      null,
    )?.use { cursor ->
      while (cursor.moveToNext()) {
        events.add(eventMapFromCursor(cursor))
      }
    }
    return events
  }

  private fun openCalendarEvent(eventId: String): Boolean {
    val id = eventId.toLongOrNull() ?: return false
    val uri = ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id)
    val intent = Intent(Intent.ACTION_VIEW).apply {
      data = uri
      addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
    return try {
      startActivity(intent)
      true
    } catch (error: ActivityNotFoundException) {
      false
    }
  }

  private fun readCalendarEvents(startMs: Long, endMs: Long): List<Map<String, Any?>> {
    if (!hasReadPermission()) return emptyList()
    if (endMs <= startMs) return emptyList()
    val uri = CalendarContract.Instances.CONTENT_URI.buildUpon()
      .appendPath(startMs.toString())
      .appendPath(endMs.toString())
      .build()
    val projection = arrayOf(
      CalendarContract.Instances.EVENT_ID,
      CalendarContract.Instances.CALENDAR_ID,
      CalendarContract.Instances.TITLE,
      CalendarContract.Instances.BEGIN,
      CalendarContract.Instances.END,
      CalendarContract.Instances.ALL_DAY,
      CalendarContract.Instances.EVENT_LOCATION,
      CalendarContract.Instances.DESCRIPTION,
    )
    val events = mutableListOf<Map<String, Any?>>()
    contentResolver.query(
      uri,
      projection,
      null,
      null,
      "${CalendarContract.Instances.BEGIN} ASC",
    )?.use { cursor ->
      while (cursor.moveToNext() && events.size < 1000) {
        val rawBegin = cursor.getLong(3)
        val rawEnd = cursor.getLong(4)
        if (rawEnd <= rawBegin) continue
        val eventId = cursor.getLong(0)
        val allDay = cursor.getInt(5) != 0
        val begin = if (allDay) utcMidnightToLocalDateMs(rawBegin) else rawBegin
        val end = if (allDay) utcMidnightToLocalDateMs(rawEnd) else rawEnd
        events.add(
          mapOf(
            "id" to "$eventId:$begin",
            "eventId" to eventId.toString(),
            "calendarId" to cursor.getLong(1).toString(),
            "title" to (cursor.getString(2) ?: ""),
            "startMs" to begin,
            "endMs" to end,
            "allDay" to allDay,
            "location" to cursor.getString(6),
            "notes" to cursor.getString(7),
          ),
        )
      }
    }
    return events
  }

  // Rebuilding the snapshot for zero hosts is pure waste on the path that runs
  // after every write, so the Dart side asks first.
  private fun hasWidgetInstances(): Boolean {
    val manager = AppWidgetManager.getInstance(this)
    val providers = listOf(
      TodoWidgetProvider::class.java,
      TodayWidgetProvider::class.java,
      CalendarWidgetProvider::class.java,
    )
    return providers.any { manager.getAppWidgetIds(ComponentName(this, it)).isNotEmpty() }
  }
}
