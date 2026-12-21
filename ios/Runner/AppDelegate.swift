import EventKit
import Flutter
import UIKit
import flutter_local_notifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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

  // Read-only EventKit bridge. The app only requests read access and never
  // creates, edits or deletes system calendar entries.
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
      case "status":
        result(self.systemCalendarStatus())
      case "requestAccess":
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

  private func readExternalCalendars(store: EKEventStore) -> [[String: Any?]] {
    guard systemCalendarStatus() == "granted" else { return [] }
    return store.calendars(for: .event).map { calendar in
      var colorValue = 0xFF5F7183
      if let cgColor = calendar.cgColor,
         let components = cgColor.components,
         components.count >= 3 {
        let red = Int(round(max(0, min(1, components[0])) * 255))
        let green = Int(round(max(0, min(1, components[1])) * 255))
        let blue = Int(round(max(0, min(1, components[2])) * 255))
        colorValue = 0xFF000000 | (red << 16) | (green << 8) | blue
      }
      return [
        "id": calendar.calendarIdentifier,
        "name": calendar.title,
        "color": colorValue,
        "account": calendar.source.title
      ]
    }
  }

  private func readExternalEvents(store: EKEventStore, startMs: Double, endMs: Double) -> [[String: Any?]] {
    guard systemCalendarStatus() == "granted", endMs > startMs else { return [] }
    let start = Date(timeIntervalSince1970: startMs / 1000.0)
    let end = Date(timeIntervalSince1970: endMs / 1000.0)
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
    let events = store.events(matching: predicate)
      .sorted { $0.startDate < $1.startDate }
      .prefix(1000)
    return events.map { event in
      let identifier = event.eventIdentifier
        ?? "\(event.calendarItemIdentifier):\(Int64(event.startDate.timeIntervalSince1970 * 1000))"
      return [
        "id": identifier,
        "calendarId": event.calendar.calendarIdentifier,
        "title": event.title ?? "",
        "startMs": Int64(event.startDate.timeIntervalSince1970 * 1000),
        "endMs": Int64(event.endDate.timeIntervalSince1970 * 1000),
        "allDay": event.isAllDay,
        "location": event.location
      ]
    }
  }
}
