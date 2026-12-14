// What the call's Live Activity shows, and its buttons. Built into both the app (which starts and updates the
// activity: Runner/CallActivityManager.swift) and the widget extension (which draws it: CallActivityWidget.swift).
import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif
#if canImport(AppIntents)
import AppIntents
#endif

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct CallActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var room: String
    /// The server's name; empty for a DM or group chat call.
    var server: String
    var dm: Bool
    /// When you got into the call: the activity counts the time up itself.
    var since: Date
    var count: Int
    /// The first few others in the call.
    var names: [String]
    var micOn: Bool
    var deafened: Bool
    /// Muted by a moderator: the Mute button can't unmute you.
    var serverMuted: Bool
    /// connecting, reconnecting or connected.
    var status: String
    /// The app's accent colour (ARGB), so the activity looks like the app.
    var accent: UInt32 = 0xFFC9F569
    /// Frosted glass on in the app: the activity is see-through too, with the accent's glow.
    var frosted: Bool = false
    /// In a one-to-one call, the other person's picture: a small JPEG (an activity's data is kept under 4 KB).
    var picture: Data? = nil
  }

  /// The call (its room or conversation): another call is another activity.
  var callId: String
}
#endif

/// A button on the activity was pressed: the app (CallActivityManager) hears it and tells Dart.
enum CallActivityActions {
  static let notification = Notification.Name("DestinovaCallActivityAction")

  static func send(_ action: String) async {
    await MainActor.run {
      NotificationCenter.default.post(name: notification, object: action)
    }
  }
}

// The buttons (iOS 17): a LiveActivityIntent runs in the app, which is still running while you're in voice.
#if canImport(AppIntents)
@available(iOS 17.0, *)
struct CallToggleMicIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Mute or unmute"
  static let isDiscoverable = false
  init() {}
  func perform() async throws -> some IntentResult {
    await CallActivityActions.send("toggleMic")
    return .result()
  }
}

@available(iOS 17.0, *)
struct CallToggleDeafenIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Deafen or undeafen"
  static let isDiscoverable = false
  init() {}
  func perform() async throws -> some IntentResult {
    await CallActivityActions.send("toggleDeafen")
    return .result()
  }
}

@available(iOS 17.0, *)
struct CallLeaveIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Leave voice"
  static let isDiscoverable = false
  init() {}
  func perform() async throws -> some IntentResult {
    await CallActivityActions.send("leave")
    return .result()
  }
}
#endif

// The intent runs in the host app. A session-specific marker lets the ReplayKit
// process handle the request even when the Flutter screen is suspended.
enum ReplayRequest {
  static var container: URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.destinovacall.app")
  }

  static func readStatus() -> [String: Any]? {
    guard let file = container?.appendingPathComponent("stream_out_status.json"),
          let data = try? Data(contentsOf: file) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
  }

  static func current(in status: [String: Any]?) -> [String: Any]? {
    guard let map = status,
          let state = map["state"] as? String, ["live", "local", "reconnecting"].contains(state),
          let at = map["at"] as? Double, abs(Date().timeIntervalSince1970 - at) < 10,
          let info = map["replay"] as? [String: Any], info["failed"] as? Bool != true else { return nil }
    return info
  }

  static func save() -> Bool {
    guard let info = current(in: readStatus()), (info["seconds"] as? Int ?? 0) > 0,
          let id = info["session"] as? String, UUID(uuidString: id) != nil,
          let url = container?.appendingPathComponent("save-" + id) else { return false }
    do {
      try Data().write(to: url, options: .atomic)
      // Only a wake-up. The app-group marker authorizes the save for this session.
      CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(rawValue: "com.destinovacall.app.saveReplay" as CFString), nil, nil, true)
      return true
    } catch { return false }
  }
}

@available(iOS 16.1, *)
struct ReplayActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable { var seconds: Int }
  let session: String
}

@available(iOS 17.0, *)
struct SaveReplayIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Save Destinova Replay"
  static let openAppWhenRun = false

  func perform() async throws -> some IntentResult & ProvidesDialog {
    if ReplayRequest.save() { return .result(dialog: "Replay requested") }
    return .result(dialog: "Start the replay buffer in Destinova first.")
  }
}
