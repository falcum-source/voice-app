// Starts, updates and ends the call's Live Activity (drawn by the widget extension, ios/CallActivity) from what Dart
// sends (lib/call_activity.dart), and passes its buttons back to Dart. iOS 16.1 and later; nothing before.
import Flutter
import Foundation
import UIKit
#if canImport(ActivityKit)
import ActivityKit
#endif

final class CallActivityManager {
  static let shared = CallActivityManager()

  private var channel: FlutterMethodChannel?
  /// The state last sent, kept to start the activity once the app is in front again: iOS only starts one then.
  private var waiting: [String: Any]?
  /// The call whose activity was started: once you swipe it away, it isn't started again for that call.
  private var started: String?

  func start(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "destinova/call_activity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "update":
        self?.update(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "end":
        self?.end()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
    NotificationCenter.default.addObserver(forName: CallActivityActions.notification, object: nil, queue: .main) {
      [weak self] note in
      if let action = note.object as? String { self?.channel?.invokeMethod(action, arguments: nil) }
    }
    NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      if let state = self?.waiting { self?.update(state) }
    }
    // One left over from before the app was closed: that call is over.
    end()
  }

  private func update(_ args: [String: Any]) {
    #if canImport(ActivityKit)
    if #available(iOS 16.1, *) { apply(args) }
    #endif
  }

  private func end() {
    waiting = nil
    started = nil
    #if canImport(ActivityKit)
    if #available(iOS 16.1, *) { endAll(except: nil) }
    #endif
  }

  #if canImport(ActivityKit)
  @available(iOS 16.1, *)
  private func apply(_ args: [String: Any]) {
    guard let callId = args["callId"] as? String else { return }
    let state = CallActivityAttributes.ContentState(
      room: args["room"] as? String ?? "",
      server: args["server"] as? String ?? "",
      dm: args["dm"] as? Bool ?? false,
      since: Date(timeIntervalSince1970: (args["since"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970),
      count: (args["count"] as? NSNumber)?.intValue ?? 1,
      names: args["names"] as? [String] ?? [],
      micOn: args["micOn"] as? Bool ?? true,
      deafened: args["deafened"] as? Bool ?? false,
      serverMuted: args["serverMuted"] as? Bool ?? false,
      status: args["status"] as? String ?? "connected"
    )
    let current = Activity<CallActivityAttributes>.activities.first {
      $0.attributes.callId == callId && $0.activityState == .active
    }
    endAll(except: current?.id)
    if let current {
      waiting = nil
      Task {
        if #available(iOS 16.2, *) {
          await current.update(ActivityContent(state: state, staleDate: nil))
        } else {
          await current.update(using: state)
        }
      }
      return
    }
    // You swiped this call's activity away.
    if started == callId {
      waiting = nil
      return
    }
    // Turned off for the app in Settings: nothing to show.
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      waiting = nil
      return
    }
    // iOS only starts one while the app is in front (e.g. moved to another room while it's in the background):
    // tried again when it comes back.
    guard UIApplication.shared.applicationState == .active else {
      waiting = args
      return
    }
    waiting = nil
    do {
      started = callId
      let attributes = CallActivityAttributes(callId: callId)
      if #available(iOS 16.2, *) {
        _ = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
      } else {
        _ = try Activity.request(attributes: attributes, contentState: state)
      }
    } catch {
      NSLog("Call activity: \(error)")
    }
  }

  @available(iOS 16.1, *)
  private func endAll(except keep: String?) {
    let old = Activity<CallActivityAttributes>.activities.filter { $0.id != keep }
    guard !old.isEmpty else { return }
    Task {
      for activity in old {
        if #available(iOS 16.2, *) {
          await activity.end(nil, dismissalPolicy: .immediate)
        } else {
          await activity.end(using: nil, dismissalPolicy: .immediate)
        }
      }
    }
  }
  #endif
}
