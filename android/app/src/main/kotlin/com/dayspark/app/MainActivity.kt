package com.dayspark.app

import android.Manifest
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
  private val CHANNEL = "com.dayspark.app/widget_commands"
  private val CALENDAR_CHANNEL = "com.dayspark.app/system_calendar"
  private val CALENDAR_PERMISSION_REQUEST = 4701
  private val CALENDAR_PREFS = "system_calendar"
  private val CALENDAR_REQUESTED_KEY = "requested"
  private var pendingCalendarPermission: MethodChannel.Result? = null
  private val calendarExecutor = Executors.newSingleThreadExecutor()
  private val mainHandler = Handler(Looper.getMainLooper())

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)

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

    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL).setMethodCallHandler { call, result ->
      when (call.method) {
        "status" -> result.success(calendarStatus())
        "requestAccess" -> requestCalendarAccess(result)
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
        else -> result.notImplemented()
      }
    }
  }

  private fun hasCalendarPermission(): Boolean {
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
    return checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED
  }

  private fun calendarStatus(): String {
    if (hasCalendarPermission()) return "granted"
    val prefs = getSharedPreferences(CALENDAR_PREFS, MODE_PRIVATE)
    return if (prefs.getBoolean(CALENDAR_REQUESTED_KEY, false)) "denied" else "notDetermined"
  }

  private fun requestCalendarAccess(result: MethodChannel.Result) {
    if (hasCalendarPermission()) {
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
    requestPermissions(arrayOf(Manifest.permission.READ_CALENDAR), CALENDAR_PERMISSION_REQUEST)
  }

  override fun onRequestPermissionsResult(
    requestCode: Int,
    permissions: Array<out String>,
    grantResults: IntArray,
  ) {
    if (requestCode == CALENDAR_PERMISSION_REQUEST) {
      getSharedPreferences(CALENDAR_PREFS, MODE_PRIVATE)
        .edit()
        .putBoolean(CALENDAR_REQUESTED_KEY, true)
        .apply()
      val result = pendingCalendarPermission
      pendingCalendarPermission = null
      result?.success(calendarStatus())
      return
    }
    super.onRequestPermissionsResult(requestCode, permissions, grantResults)
  }

  private fun runCalendarTask(
    result: MethodChannel.Result,
    task: () -> Any?,
  ) {
    calendarExecutor.execute {
      try {
        val value = task()
        mainHandler.post { result.success(value) }
      } catch (error: SecurityException) {
        mainHandler.post { result.success(emptyList<Map<String, Any?>>()) }
      } catch (error: Exception) {
        mainHandler.post { result.error("CALENDAR_READ_FAILED", error.message, null) }
      }
    }
  }

  private fun readCalendars(): List<Map<String, Any?>> {
    if (!hasCalendarPermission()) return emptyList()
    val projection = arrayOf(
      CalendarContract.Calendars._ID,
      CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
      CalendarContract.Calendars.CALENDAR_COLOR,
      CalendarContract.Calendars.ACCOUNT_NAME,
    )
    val calendars = mutableListOf<Map<String, Any?>>()
    contentResolver.query(
      CalendarContract.Calendars.CONTENT_URI,
      projection,
      null,
      null,
      "${CalendarContract.Calendars.CALENDAR_DISPLAY_NAME} ASC",
    )?.use { cursor ->
      while (cursor.moveToNext()) {
        calendars.add(
          mapOf(
            "id" to cursor.getLong(0).toString(),
            "name" to (cursor.getString(1) ?: ""),
            "color" to if (cursor.isNull(2)) 0xFF5F7183.toInt() else cursor.getInt(2),
            "account" to cursor.getString(3),
          ),
        )
      }
    }
    return calendars
  }

  private fun readCalendarEvents(startMs: Long, endMs: Long): List<Map<String, Any?>> {
    if (!hasCalendarPermission()) return emptyList()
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
        val begin = cursor.getLong(3)
        val end = cursor.getLong(4)
        if (end <= begin) continue
        events.add(
          mapOf(
            "id" to "${cursor.getLong(0)}:$begin",
            "calendarId" to cursor.getLong(1).toString(),
            "title" to (cursor.getString(2) ?: ""),
            "startMs" to begin,
            "endMs" to end,
            "allDay" to (cursor.getInt(5) != 0),
            "location" to cursor.getString(6),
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
