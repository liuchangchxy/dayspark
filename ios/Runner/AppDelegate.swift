import EventKit
import Flutter
import UIKit
import flutter_local_notifications
import workmanager_apple

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let dedicatedCalendarName = "DaySpark"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // BGAppRefreshTask handlers must be registered before launch completes.
    // The identifier matches kBackgroundSyncUniqueName in
    // lib/domain/sync/background_sync.dart and Info.plist's
    // BGTaskSchedulerPermittedIdentifiers; the Dart side only submits the
    // request once a logged-in, sync-enabled self-hosted account exists.
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.dayspark.app.backgroundSync",
      earliestBeginInSeconds: NSNumber(value: 15 * 60)
    )
    // The background isolate boots a headless Flutter engine of its own, so
    // it needs the generated registrant before secure storage / path_provider
    // / drift can open the same database and credentials as the UI isolate.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // A notification action tapped while the app is suspended/terminated runs
    // in a headless Flutter engine. Without this registrant the action isolate
    // has no plugins (and the plugin asserts), so Snooze could not open the
    // database or schedule its notification.
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // UIScene hosts the FlutterViewController in SceneDelegate, so
    // `window?.rootViewController` is nil in didFinishLaunchingWithOptions.
    // Register the app channels from the implicit engine's plugin registry,
    // which exists regardless of who owns the view controller.
    if let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "DaysparkChannels"
    ) {
      let messenger = registrar.messenger()
      registerWidgetCommandsChannel(messenger: messenger)
      registerSystemCalendarChannel(messenger: messenger)
      registerAppSettingsChannel(messenger: messenger)
    }
  }

  // Opens this app's page in the system Settings app, where a user who denied
  // notifications can turn them back on. There is no public deep link into the
  // per-app notification pane, so the app settings page is the honest target.
  private func registerAppSettingsChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.dayspark.app/app_settings", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "openNotificationSettings":
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
          result(false)
          return
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { opened in
            result(opened)
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func registerWidgetCommandsChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.dayspark.app/widget_commands", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let appGroupId = "group.com.dayspark.app"
      let defaults = UserDefaults(suiteName: appGroupId)
      switch call.method {
      case "getPendingCommands":
        var commands: [[String: String]] = []
        if let dict = defaults?.dictionaryRepresentation() {
          for (key, val) in dict {
            if key.hasPrefix("widget_command_"), let str = val as? String {
              let commandId = String(key.dropFirst("widget_command_".count))
              commands.append([
                "commandId": commandId,
                "raw": str
              ])
            }
          }
        }
        result(commands)
      case "ackCommand":
        guard let args = call.arguments as? [String: Any],
              let commandId = args["commandId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "commandId required", details: nil))
          return
        }
        defaults?.removeObject(forKey: "widget_command_\(commandId)")
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // EventKit bridge. Reads every readable system calendar live (never cached
  // in DaySpark's database). Writes are only ever directed at the dedicated
  // local "DaySpark" calendar created by this app.
  private func registerSystemCalendarChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.dayspark.app/system_calendar",
      binaryMessenger: messenger
    )
    let store = EKEventStore()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result("unsupported")
        return
      }
      switch call.method {
      case "status", "writeStatus":
        result(self.systemCalendarStatus())
      case "requestAccess", "requestWriteAccess":
        self.requestSystemCalendarAccess(store: store, result: result)
      case "listCalendars":
        result(self.readExternalCalendars(store: store))
      case "listEvents":
        guard let args = call.arguments as? [String: Any],
              let startMs = (args["startMs"] as? NSNumber)?.doubleValue,
              let endMs = (args["endMs"] as? NSNumber)?.doubleValue else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "startMs and endMs required", details: nil))
          return
        }
        result(self.readExternalEvents(store: store, startMs: startMs, endMs: endMs))
      case "ensureDedicatedCalendar":
        guard let args = call.arguments as? [String: Any],
              let name = args["name"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "name required", details: nil))
          return
        }
        let existingId = args["existingId"] as? String
        result(self.ensureDedicatedCalendar(store: store, name: name, existingId: existingId))
      case "deleteDedicatedCalendar":
        guard let args = call.arguments as? [String: Any],
              let calendarId = args["calendarId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "calendarId required", details: nil))
          return
        }
        result(self.deleteDedicatedCalendar(store: store, calendarId: calendarId))
      case "createEvent":
        guard let args = call.arguments as? [String: Any],
              let calendarId = args["calendarId"] as? String,
              let draft = self.parseDraft(args) else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "calendarId and event fields required", details: nil))
          return
        }
        result(self.createEvent(store: store, calendarId: calendarId, draft: draft))
      case "updateEvent":
        guard let args = call.arguments as? [String: Any],
              let eventId = args["eventId"] as? String,
              let calendarId = args["calendarId"] as? String,
              let draft = self.parseDraft(args) else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "eventId, calendarId and event fields required", details: nil))
          return
        }
        result(self.updateEvent(store: store, eventId: eventId, calendarId: calendarId, draft: draft))
      case "deleteEvent":
        guard let args = call.arguments as? [String: Any],
              let eventId = args["eventId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "eventId required", details: nil))
          return
        }
        result(self.deleteEvent(store: store, eventId: eventId))
      case "getEventsByIds":
        guard let args = call.arguments as? [String: Any],
              let eventIds = args["eventIds"] as? [String] else {
          result([])
          return
        }
        result(self.readEventsByIds(store: store, eventIds: eventIds))
      case "openInSystemCalendar":
        guard let args = call.arguments as? [String: Any],
              let eventId = args["eventId"] as? String else {
          result(FlutterError(code: "INVALID_ARGUMENT", message: "eventId required", details: nil))
          return
        }
        let startMs = (args["startMs"] as? NSNumber)?.doubleValue
        self.openInSystemCalendar(store: store, eventId: eventId, startMs: startMs, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func systemCalendarStatus() -> String {
    let status = EKEventStore.authorizationStatus(for: .event)
    if #available(iOS 17.0, *) {
      switch status {
      case .fullAccess, .authorized:
        return "granted"
      case .notDetermined:
        return "notDetermined"
      default:
        return "denied"
      }
    } else {
      switch status {
      case .authorized:
        return "granted"
      case .notDetermined:
        return "notDetermined"
      default:
        return "denied"
      }
    }
  }

  private func requestSystemCalendarAccess(store: EKEventStore, result: @escaping FlutterResult) {
    if systemCalendarStatus() == "granted" {
      result("granted")
      return
    }
    if #available(iOS 17.0, *) {
      store.requestFullAccessToEvents { _, _ in
        DispatchQueue.main.async {
          result(self.systemCalendarStatus())
        }
      }
    } else {
      store.requestAccess(to: .event) { _, _ in
        DispatchQueue.main.async {
          result(self.systemCalendarStatus())
        }
      }
    }
  }

  private func calendarColorValue(_ calendar: EKCalendar) -> Int {
    var colorValue = 0xFF5F7183
    if let cgColor = calendar.cgColor,
       let components = cgColor.components,
       components.count >= 3 {
      let red = Int(round(max(0, min(1, components[0])) * 255))
      let green = Int(round(max(0, min(1, components[1])) * 255))
      let blue = Int(round(max(0, min(1, components[2])) * 255))
      colorValue = 0xFF000000 | (red << 16) | (green << 8) | blue
    }
    return colorValue
  }

  private func calendarToMap(_ calendar: EKCalendar) -> [String: Any?] {
    return [
      "id": calendar.calendarIdentifier,
      "name": calendar.title,
      "color": calendarColorValue(calendar),
      "account": calendar.source.title,
      "accountType": calendar.source.sourceType == .local ? "LOCAL" : "OTHER",
      "local": calendar.source.sourceType == .local
    ]
  }

  private func readExternalCalendars(store: EKEventStore) -> [[String: Any?]] {
    guard systemCalendarStatus() == "granted" else { return [] }
    return store.calendars(for: .event).map { calendar in calendarToMap(calendar) }
  }

  private func isDedicatedCalendar(_ calendar: EKCalendar) -> Bool {
    return calendar.source.sourceType == .local && calendar.title == dedicatedCalendarName
  }

  private func ensureDedicatedCalendar(store: EKEventStore, name: String, existingId: String?) -> [String: Any?]? {
    guard systemCalendarStatus() == "granted" else { return nil }
    if let existingId = existingId,
       let existing = store.calendar(withIdentifier: existingId),
       isDedicatedCalendar(existing) {
      return calendarToMap(existing)
    }
    if let existing = store.calendars(for: .event).first(where: { isDedicatedCalendar($0) }) {
      return calendarToMap(existing)
    }
    let calendar = EKCalendar(for: .event, eventStore: store)
    // The dedicated calendar title is fixed so callers cannot create a
    // non-DaySpark local calendar through this channel.
    calendar.title = dedicatedCalendarName
    // Only a local source is allowed: the dedicated calendar must never be
    // created inside the user's iCloud/Exchange/Google account.
    guard let localSource = store.sources.first(where: { $0.sourceType == .local }) else {
      return nil
    }
    calendar.source = localSource
    do {
      try store.saveCalendar(calendar, commit: true)
    } catch {
      return nil
    }
    return calendarToMap(calendar)
  }

  private func deleteDedicatedCalendar(store: EKEventStore, calendarId: String) -> Bool {
    guard systemCalendarStatus() == "granted" else { return false }
    guard let calendar = store.calendar(withIdentifier: calendarId),
          isDedicatedCalendar(calendar) else {
      return false
    }
    do {
      try store.removeCalendar(calendar, commit: true)
      return true
    } catch {
      return false
    }
  }

  private struct EventDraft {
    let title: String
    let startMs: Double
    let endMs: Double
    let allDay: Bool
    let location: String?
    let notes: String?
  }

  private func parseDraft(_ args: [String: Any]) -> EventDraft? {
    guard let title = args["title"] as? String,
          let startMs = (args["startMs"] as? NSNumber)?.doubleValue,
          let endMs = (args["endMs"] as? NSNumber)?.doubleValue else {
      return nil
    }
    return EventDraft(
      title: title,
      startMs: startMs,
      endMs: endMs,
      allDay: (args["allDay"] as? Bool) ?? false,
      location: args["location"] as? String,
      notes: args["notes"] as? String
    )
  }

  private func localDateStart(_ ms: Double) -> Date {
    let date = Date(timeIntervalSince1970: ms / 1000.0)
    return Calendar.current.startOfDay(for: date)
  }

  private func resolveDates(startMs: Double, endMs: Double, allDay: Bool) -> (Date, Date)? {
    if allDay {
      let start = localDateStart(startMs)
      var end = localDateStart(endMs)
      if end <= start {
        end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
      }
      return (start, end)
    }
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    if end <= start { return nil }
    return (start, end)
  }

  private func eventToMap(_ event: EKEvent) -> [String: Any?] {
    let eventId = event.eventIdentifier ?? event.calendarItemIdentifier
    var startDate = event.startDate ?? Date()
    var endDate = event.endDate ?? startDate
    if event.isAllDay {
      let calendar = Calendar.current
      let start = calendar.startOfDay(for: startDate)
      let endDay = calendar.startOfDay(for: endDate)
      var end: Date
      if endDate > endDay {
        end = calendar.date(byAdding: .day, value: 1, to: endDay) ?? endDay
      } else if endDay <= start {
        end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
      } else {
        end = endDay
      }
      startDate = start
      endDate = end
    }
    let startMs = Int64(startDate.timeIntervalSince1970 * 1000)
    let endMs = Int64(endDate.timeIntervalSince1970 * 1000)
    let location = (event.location?.isEmpty ?? true) ? nil : event.location
    let notes = (event.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) ? nil : event.notes
    return [
      "id": "\(eventId):\(startMs)",
      "eventId": eventId,
      "calendarId": event.calendar.calendarIdentifier,
      "title": event.title ?? "",
      "startMs": startMs,
      "endMs": endMs,
      "allDay": event.isAllDay,
      "location": location,
      "notes": notes
    ]
  }

  private func readExternalEvents(store: EKEventStore, startMs: Double, endMs: Double) -> [[String: Any?]] {
    guard systemCalendarStatus() == "granted", endMs > startMs else { return [] }
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
    let events = store.events(matching: predicate)
      .sorted { $0.startDate < $1.startDate }
      .prefix(1000)
    return events.map { event in eventToMap(event) }
  }

  private func readEventsByIds(store: EKEventStore, eventIds: [String]) -> [[String: Any?]] {
    guard systemCalendarStatus() == "granted" else { return [] }
    var out: [[String: Any?]] = []
    for id in eventIds {
      if let event = store.event(withIdentifier: id) {
        out.append(eventToMap(event))
      }
    }
    return out
  }

  private func createEvent(store: EKEventStore, calendarId: String, draft: EventDraft) -> [String: Any?]? {
    guard systemCalendarStatus() == "granted",
          let calendar = store.calendar(withIdentifier: calendarId),
          isDedicatedCalendar(calendar),
          let (start, end) = resolveDates(startMs: draft.startMs, endMs: draft.endMs, allDay: draft.allDay) else {
      return nil
    }
    let event = EKEvent(eventStore: store)
    event.calendar = calendar
    event.title = draft.title
    event.startDate = start
    event.endDate = end
    event.isAllDay = draft.allDay
    event.location = draft.location
    event.notes = draft.notes
    do {
      try store.save(event, span: .thisEvent, commit: true)
    } catch {
      return nil
    }
    return eventToMap(event)
  }

  private func updateEvent(store: EKEventStore, eventId: String, calendarId: String, draft: EventDraft) -> [String: Any?]? {
    guard systemCalendarStatus() == "granted",
          let event = store.event(withIdentifier: eventId),
          event.calendar.calendarIdentifier == calendarId,
          isDedicatedCalendar(event.calendar),
          let (start, end) = resolveDates(startMs: draft.startMs, endMs: draft.endMs, allDay: draft.allDay) else {
      return nil
    }
    event.title = draft.title
    event.startDate = start
    event.endDate = end
    event.isAllDay = draft.allDay
    event.location = draft.location
    event.notes = draft.notes
    do {
      try store.save(event, span: .thisEvent, commit: true)
    } catch {
      return nil
    }
    return eventToMap(event)
  }

  private func deleteEvent(store: EKEventStore, eventId: String) -> Bool {
    guard systemCalendarStatus() == "granted" else { return false }
    guard let event = store.event(withIdentifier: eventId) else {
      // Already gone from the system calendar: deleting is idempotent.
      return true
    }
    guard isDedicatedCalendar(event.calendar) else { return false }
    do {
      try store.remove(event, span: .thisEvent, commit: true)
      return true
    } catch {
      return false
    }
  }

  private func openInSystemCalendar(store: EKEventStore, eventId: String, startMs: Double?, result: @escaping FlutterResult) {
    let eventDate = store.event(withIdentifier: eventId)?.startDate
      ?? startMs.map { Date(timeIntervalSince1970: $0 / 1000.0) }
      ?? Date()
    let seconds = Int(eventDate.timeIntervalSinceReferenceDate)
    guard let url = URL(string: "calshow:\(seconds)") else {
      result(false)
      return
    }
    UIApplication.shared.open(url, options: [:]) { success in
      result(success)
    }
  }
}
