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
    if #available(iOS 16.1, *) {
      pictureFrom = nil
      pictureMade = nil
      endAll(except: nil)
    }
    #endif
  }

  #if canImport(ActivityKit)
  @available(iOS 16.1, *)
  private func apply(_ args: [String: Any]) {
    guard let callId = args["callId"] as? String else { return }
    var state = CallActivityAttributes.ContentState(
      room: args["room"] as? String ?? "",
      server: args["server"] as? String ?? "",
      dm: args["dm"] as? Bool ?? false,
      since: Date(timeIntervalSince1970: (args["since"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970),
      count: (args["count"] as? NSNumber)?.intValue ?? 1,
      names: args["names"] as? [String] ?? [],
      micOn: args["micOn"] as? Bool ?? true,
      deafened: args["deafened"] as? Bool ?? false,
      serverMuted: args["serverMuted"] as? Bool ?? false,
      status: args["status"] as? String ?? "connected",
      accent: (args["accent"] as? NSNumber)?.uint32Value ?? 0xFFC9F569,
      frosted: args["frosted"] as? Bool ?? false,
      picture: smallPicture(args["picture"] as? FlutterStandardTypedData)
    )
    // iOS refuses an activity whose data is over 4 KB: without the picture then.
    if let size = try? JSONEncoder().encode(state).count, size > 3600 { state.picture = nil }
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
      let attributes = CallActivityAttributes(callId: callId)
      if #available(iOS 16.2, *) {
        _ = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil))
      } else {
        _ = try Activity.request(attributes: attributes, contentState: state)
      }
      started = callId
    } catch {
      // A refused start is different from swiping away a successful activity.
      // Retry the last state when the app returns to the foreground.
      waiting = args
      NSLog("Call activity: \(error)")
    }
  }

  /// The picture as a small JPEG that fits in the activity's data (it's shown at 44 points): the last one is kept, so
  /// it isn't made again on every update.
  private var pictureFrom: Data?
  private var pictureMade: Data?

  private func smallPicture(_ bytes: FlutterStandardTypedData?) -> Data? {
    guard let data = bytes?.data else { return nil }
    if data == pictureFrom { return pictureMade }
    pictureFrom = data
    pictureMade = nil
    guard let image = UIImage(data: data) else { return nil }
    for side in [96.0, 80.0, 64.0, 48.0] {
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let size = CGSize(width: side, height: side)
      // Cropped to a square from the middle.
      let scale = max(side / image.size.width, side / image.size.height)
      let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
      let small = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
        UIColor(red: 0.08, green: 0.09, blue: 0.10, alpha: 1).setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
      }
      for quality in [0.7, 0.5, 0.35] {
        if let jpeg = small.jpegData(compressionQuality: quality), jpeg.count <= 2000 {
          pictureMade = jpeg
          return jpeg
        }
      }
    }
    return nil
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
