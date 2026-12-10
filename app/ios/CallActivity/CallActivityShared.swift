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
