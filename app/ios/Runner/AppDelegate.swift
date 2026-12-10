import AVFoundation
import Flutter
import Photos
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Push notifications through Apple (lib/push.dart): the token goes to Dart, which gives it to the server; a tapped
  // push opens its chat (kept in pendingTarget until Dart has taken it, for one tapped while the app was closed).
  private var pushChannel: FlutterMethodChannel?
  private var pendingTarget: String?
  private var deviceChannel: FlutterMethodChannel?
  /// Tells Dart the app's window was closed, so it hangs up before the app quits (SceneDelegate.swift).
  static var closingChannel: FlutterMethodChannel?

  /// A video's first frame, turned the way it's shown, at most [size] on its long side, as a JPEG.
  static func videoFrame(path: String, size: Int, done: @escaping (Data?) -> Void) {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: size, height: size)
    let jpeg = { (image: CGImage?) in done(image.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.85) }) }
    if #available(iOS 16, *) {
      generator.generateCGImageAsynchronously(for: .zero) { image, _, _ in jpeg(image) }
    } else {
      DispatchQueue.global(qos: .userInitiated).async { jpeg(try? generator.copyCGImage(at: .zero, actualTime: nil)) }
    }
  }

  /// The app's processor time so far (all its threads, user and system), in seconds.
  static func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
  }

  /// The app's memory as iOS counts it against its limit (the same as Xcode's memory gauge).
  static func memoryMb() -> Double? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : nil
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notifications (flutter_local_notifications): tapping one opens its chat.
    UNUserNotificationCenter.current().delegate = self
    // Dark behind Flutter, not white: wherever the Flutter view doesn't cover the window for a moment (an iPad
    // resizing or rotating, the keyboard, under the home indicator), the app's rail colour shows instead.
    // Only the window, never the Flutter view itself: changing that view's colour can make iOS redraw it from a
    // snapshot, and when Flutter has none ready the whole app showed only this dark colour until something moved.
    NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { note in
      guard let scene = note.object as? UIWindowScene else { return }
      let dark = UIColor(red: 0x11 / 255.0, green: 0x12 / 255.0, blue: 0x15 / 255.0, alpha: 1)
      // Only the app's own window (the one Flutter draws in): scene.windows also holds iOS's keyboard windows, and one
      // of them (UITextEffectsWindow) covers the whole screen; coloured, it hid the app behind dark with only the
      // keyboard showing.
      for window in scene.windows
      where window.rootViewController is FlutterViewController && window.backgroundColor != dark {
        window.backgroundColor = dark
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The microphone clean-up against handling noise (MicCleanup.m).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MicCleanup") {
      MicCleanup.start(messenger: registrar.messenger())
    }
    // How hot the device is and the app's own use (lib/device_heat.dart): the performance report, and doing less
    // while iOS says it's hot.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaDevice") {
      let channel = FlutterMethodChannel(name: "destinova/device", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        switch call.method {
        case "thermal":
          result(ProcessInfo.processInfo.thermalState.rawValue)
        case "usage":
          var got: [String: Any] = [
            "cpuSeconds": AppDelegate.cpuSeconds(),
            "thermal": ProcessInfo.processInfo.thermalState.rawValue,
          ]
          if let memory = AppDelegate.memoryMb() { got["memoryMb"] = memory }
          result(got)
        case "model":
          var info = utsname()
          uname(&info)
          let model = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
          }
          result(model)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      deviceChannel = channel
      AppDelegate.closingChannel = FlutterMethodChannel(name: "destinova/closing", binaryMessenger: registrar.messenger())
      // Coming back to the app, or a screenshot (iOS takes its own picture of the app for both), could leave the
      // screen showing only the dark background until something on it changed: Dart draws a fresh frame then
      // (lib/device_heat.dart).
      for name in [UIApplication.didBecomeActiveNotification, UIApplication.userDidTakeScreenshotNotification] {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          self?.deviceChannel?.invokeMethod("redraw", arguments: nil)
        }
      }
      NotificationCenter.default.addObserver(
        forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in
        self?.deviceChannel?.invokeMethod("thermal", arguments: ProcessInfo.processInfo.thermalState.rawValue)
      }
    }
    // Saving a picture or video from a chat into Photos (lib/file_saver_io.dart): "saved", or "denied" when you
    // haven't let Destinova add to your photos.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaFiles") {
      let channel = FlutterMethodChannel(name: "destinova/files", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        // A video's first frame as a JPEG (lib/video_poster_io.dart), for one sent to an encrypted chat; nil when it
        // can't be read.
        if call.method == "videoFrame" {
          guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
            return result(nil)
          }
          let size = (args["size"] as? Int) ?? 640
          AppDelegate.videoFrame(path: path, size: size) { jpeg in
            DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
          }
          return
        }
        guard call.method == "saveMedia", let args = call.arguments as? [String: String],
          let path = args["path"], let type = args["type"]
        else { return result(FlutterMethodNotImplemented) }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
          guard status == .authorized || status == .limited else {
            return DispatchQueue.main.async { result("denied") }
          }
          PHPhotoLibrary.shared().performChanges({
            let options = PHAssetResourceCreationOptions()
            options.originalFilename = args["name"]
            PHAssetCreationRequest.forAsset().addResource(
              with: type.hasPrefix("video/") ? .video : .photo, fileURL: URL(fileURLWithPath: path), options: options)
          }) { done, error in
            DispatchQueue.main.async {
              if done {
                result("saved")
              } else {
                result(FlutterError(code: "save", message: error?.localizedDescription, details: nil))
              }
            }
          }
        }
      }
    }
    // The call on the lock screen and in the Dynamic Island (CallActivityManager.swift, lib/call_activity.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaCallActivity") {
      CallActivityManager.shared.start(messenger: registrar.messenger())
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaPush") {
      let channel = FlutterMethodChannel(name: "destinova/push", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "register":
          UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
          }
          result(nil)
        case "shareKey":
          // Your encryption key, for the notification extension (NotificationService) to open encrypted messages in
          // pushes; nil on signing out. Kept in the app group, as the app keeps it in its own settings.
          let shared = UserDefaults(suiteName: "group.com.destinovacall.app")
          let key = call.arguments as? [String: String]
          if let key, let mine = key["private"], let pub = key["public"] {
            shared?.set(mine, forKey: "e2ee.private")
            shared?.set(pub, forKey: "e2ee.public")
          } else {
            shared?.removeObject(forKey: "e2ee.private")
            shared?.removeObject(forKey: "e2ee.public")
          }
          result(nil)
        case "clear":
          // Chats you've read in the app (lib/push.dart): their pushes leave Notification Centre.
          guard let targets = call.arguments as? [String], !targets.isEmpty else { return result(nil) }
          let read = Set(targets)
          let center = UNUserNotificationCenter.current()
          center.getDeliveredNotifications { delivered in
            let ids = delivered.filter {
              guard let target = $0.request.content.userInfo["target"] as? String else { return false }
              return read.contains(target)
            }.map { $0.request.identifier }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
          }
          result(nil)
        case "takeOpened":
          result(self?.pendingTarget)
          self?.pendingTarget = nil
        default:
          result(FlutterMethodNotImplemented)
        }
      }
      pushChannel = channel
    }
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    let token = deviceToken.map { String(format: "%02x", $0) }.joined()
    pushChannel?.invokeMethod("token", arguments: token)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    pushChannel?.invokeMethod("error", arguments: error.localizedDescription)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  private func isPush(_ notification: UNNotification) -> Bool {
    notification.request.trigger is UNPushNotificationTrigger
  }

  // A push while the app is open in front: not shown (the app tells you itself, as for everything else).
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if isPush(notification) {
      completionHandler([])
      return
    }
    super.userNotificationCenter(center, willPresent: notification, withCompletionHandler: completionHandler)
  }

  // A push tapped: its chat opens (the app's own notifications go to flutter_local_notifications as before).
  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard isPush(response.notification) else {
      super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
      return
    }
    if let target = response.notification.request.content.userInfo["target"] as? String {
      pendingTarget = target
      pushChannel?.invokeMethod("opened", arguments: target) { [weak self] answer in
        // Dart has it (it opens the chat once your chats have loaded).
        if let taken = answer as? Bool, taken, self?.pendingTarget == target { self?.pendingTarget = nil }
      }
    }
    completionHandler()
  }
}
