import AVFoundation
import AuthenticationServices
import WebKit
import CryptoKit
import Security
import Flutter
import Metal
import Photos
import ReplayKit
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Push notifications through Apple (lib/push.dart): the token goes to Dart, which gives it to the server; a tapped
  // push opens its chat (kept in pendingTarget until Dart has taken it, for one tapped while the app was closed).
  private var pushChannel: FlutterMethodChannel?
  private var registration = 0
  private var pendingTarget: String?
  private var deviceChannel: FlutterMethodChannel?
  private var snowChannel: FlutterMethodChannel?
  /// Tells Dart the app's window was closed, so it hangs up before the app quits (SceneDelegate.swift).
  static var closingChannel: FlutterMethodChannel?
  private static var iconWaiter: NSObjectProtocol?

  /// Sets the home-screen icon ([name] nil: the app's own), once the app is in front. Answers nil, or why it failed.
  static func setAppIcon(_ name: String?, result: @escaping FlutterResult) {
    let app = UIApplication.shared
    guard app.supportsAlternateIcons else {
      result("This build has no other icons")
      return
    }
    if app.applicationState != .active {
      if let waiter = iconWaiter { NotificationCenter.default.removeObserver(waiter) }
      iconWaiter = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
      ) { _ in
        if let waiter = iconWaiter { NotificationCenter.default.removeObserver(waiter) }
        iconWaiter = nil
        // A moment after coming to the front, or iOS may still refuse.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { setAppIcon(name, result: result) }
      }
      return
    }
    if app.alternateIconName == name {
      result(nil)
      return
    }
    app.setAlternateIconName(name) { error in
      if let error { NSLog("App icon: \(error.localizedDescription)") }
      DispatchQueue.main.async { result(error?.localizedDescription) }
    }
  }

  /// A video scrambled ([seal]) or opened from one file into another, in the format of the "destinova/aes" channel's
  /// seal and open. The file is mapped rather than read, so it isn't in the app's memory besides what comes out. True once
  /// that's written, false when it can't be opened with this key: nothing is written then.
  static func aesFile(key: SymmetricKey, aad: Data, from: URL, to: URL, seal: Bool) throws -> Bool {
    let input = try Data(contentsOf: from, options: .alwaysMapped)
    let out: Data?
    if seal {
      out = try AES.GCM.seal(input, using: key, authenticating: aad).combined
    } else {
      out = (try? AES.GCM.SealedBox(combined: input)).flatMap { try? AES.GCM.open($0, using: key, authenticating: aad) }
    }
    guard let out else { return false }
    do {
      try out.write(to: to)
    } catch {
      try? FileManager.default.removeItem(at: to)
      throw error
    }
    return true
  }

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

  /// What the app's memory is made of, for the performance report (lib/app_usage_io.dart), in MB: the total iOS counts
  /// (phys_footprint), the graphics memory (Metal: what's drawn, pictures on screen, blur buffers; on a phone it's part
  /// of the total, unlike a computer's graphics card), native code's memory (malloc: Flutter's engine, the voice
  /// engine, plugins) and what iOS has compressed (part of the total). The rest is mostly Dart's own.
  static let metal = MTLCreateSystemDefaultDevice()
  static func memoryParts() -> [String: Double] {
    let mb = 1_048_576.0
    var parts: [String: Double] = [:]
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    if status == KERN_SUCCESS {
      parts["total"] = Double(info.phys_footprint) / mb
      parts["compressed"] = Double(info.compressed) / mb
    }
    if let device = metal { parts["graphics"] = Double(device.currentAllocatedSize) / mb }
    var heap = malloc_statistics_t()
    malloc_zone_statistics(nil, &heap)
    parts["nativeHeap"] = Double(heap.size_in_use) / mb
    return parts
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Migrate only the pre-existing chat key in place. Never remove the key during startup.
    // Retry once the phone is unlocked if a background launch happened while locked.
    if application.isProtectedDataAvailable {
      Self.migrateNotificationKey()
    } else {
      NotificationCenter.default.addObserver(self, selector: #selector(protectedDataReady),
        name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }
    // Remove copies left by older builds. NotificationService now uses Keychain.
    let oldKeys = UserDefaults(suiteName: "group.com.destinovacall.app")
    oldKeys?.removeObject(forKey: "e2ee.private")
    oldKeys?.removeObject(forKey: "e2ee.public")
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

  @objc private func protectedDataReady(_ notification: Notification) {
    NotificationCenter.default.removeObserver(self, name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    Self.migrateNotificationKey()
  }

  private static func migrateNotificationKey() {
    // Match secret_store_native.dart. The session is a separate, unlocked-only item.
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccessGroup as String: "group.com.destinovacall.app",
      kSecAttrService as String: "Destinova.encryption",
      kSecAttrAccount as String: "e2ee.key",
      kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
    ]
    let update = [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
    let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
    if status != errSecSuccess && status != errSecItemNotFound {
      NSLog("Unable to migrate notification key accessibility (%d)", status)
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The microphone clean-up against handling noise (MicCleanup.m).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MicCleanup") {
      MicCleanup.start(messenger: registrar.messenger())
      ScreenPlayer.start(messenger: registrar.messenger())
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
          // Only while a performance report records.
          if (call.arguments as? [String: Any])?["recording"] as? Bool == true {
            let busy = BusyWatch.shared.take()
            got["busyTimes"] = busy.times
            got["busyLongestMs"] = busy.longestMs
            got["maxHz"] = UIScreen.main.maximumFramesPerSecond
            got["lowPower"] = ProcessInfo.processInfo.isLowPowerModeEnabled
          }
          result(got)
        case "memory":
          result(AppDelegate.memoryParts())
        case "model":
          var info = utsname()
          uname(&info)
          let model = withUnsafeBytes(of: &info.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
          }
          result(model)
        case "setAppIcon":
          // The home-screen icon in the appearance's colour (lib/ui/app_logo.dart): one of the AppIcon-<name> icons
          // built into the app, or nil for its own. iOS shows a note each time it changes, so only when it differs.
          // iOS refuses while the app isn't in front (as at its start): then it's done once the app is.
          let name = (call.arguments as? [String: Any])?["name"] as? String
          AppDelegate.setAppIcon(name, result: result)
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
    // Pictures, videos and files in encrypted chats (lib/e2ee.dart), scrambled and opened with the phone's own AES
    // (CryptoKit, done by the chip) off the main thread: the app's Dart AES took a full core for seconds on a video
    // and stuttered the screen. Same format as Dart's: nonce (12), scrambled bytes, tag (16).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaAes") {
      let channel = FlutterMethodChannel(name: "destinova/aes", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "sealFile" || call.method == "openFile" {
          guard let args = call.arguments as? [String: Any],
            let key = (args["key"] as? FlutterStandardTypedData)?.data,
            let aad = (args["aad"] as? FlutterStandardTypedData)?.data,
            let from = args["from"] as? String, let to = args["to"] as? String
          else { return result(FlutterMethodNotImplemented) }
          let seal = call.method == "sealFile"
          DispatchQueue.global(qos: .userInitiated).async {
            let done: Any?
            do {
              done = try AppDelegate.aesFile(
                key: SymmetricKey(data: key), aad: aad, from: URL(fileURLWithPath: from), to: URL(fileURLWithPath: to),
                seal: seal)
            } catch {
              done = FlutterError(code: "file", message: error.localizedDescription, details: nil)
            }
            DispatchQueue.main.async { result(done) }
          }
          return
        }
        guard let args = call.arguments as? [String: Any],
          let key = (args["key"] as? FlutterStandardTypedData)?.data,
          let aad = (args["aad"] as? FlutterStandardTypedData)?.data,
          let data = (args["data"] as? FlutterStandardTypedData)?.data,
          call.method == "seal" || call.method == "open"
        else { return result(FlutterMethodNotImplemented) }
        let seal = call.method == "seal"
        DispatchQueue.global(qos: .userInitiated).async {
          let out: Data?
          if seal {
            out = (try? AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: aad))?.combined
          } else {
            out = (try? AES.GCM.SealedBox(combined: data)).flatMap {
              try? AES.GCM.open($0, using: SymmetricKey(data: key), authenticating: aad)
            }
          }
          DispatchQueue.main.async { result(out.map { FlutterStandardTypedData(bytes: $0) }) }
        }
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
    // The falling snow, drawn by iOS over the app (SnowOverlay below, lib/ui/snowfall.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaSnow") {
      let channel = FlutterMethodChannel(name: "destinova/snow", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "set", let args = call.arguments as? [String: Any] {
          SnowOverlay.apply(args)
          result(true)
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
      snowChannel = channel
    }
    // Streaming the screen to Twitch or YouTube (StreamOutBridge below, lib/stream_out.dart).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DestinovaStream") {
      StreamOutBridge.start(messenger: registrar.messenger())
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
          self?.registration += 1
          let registration = self?.registration
          UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
            DispatchQueue.main.async {
              guard let self, self.registration == registration else { return }
              UIApplication.shared.registerForRemoteNotifications()
            }
          }
          result(nil)
        case "clear":
          // Chats you've read in the app (lib/push.dart): their pushes leave Notification Centre.
          guard let targets = call.arguments as? [String], !targets.isEmpty else { return result(nil) }
          AppDelegate.clearPushes(targets)
          result(nil)
        case "signedOut":
          self?.registration += 1
          UIApplication.shared.unregisterForRemoteNotifications()
          self?.pendingTarget = nil
          UNUserNotificationCenter.current().removeAllDeliveredNotifications()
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

  /// Takes the pushes about these chats (their `target`: 'dm:…' or 'group:…') out of Notification Centre and off the
  /// lock screen; [done] once they're gone.
  static func clearPushes(_ targets: [String], done: (() -> Void)? = nil) {
    let read = Set(targets)
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { delivered in
      let ids = delivered.filter {
        guard let target = $0.request.content.userInfo["target"] as? String else { return false }
        return read.contains(target)
      }.map { $0.request.identifier }
      guard !ids.isEmpty else {
        done?()
        return
      }
      center.removeDeliveredNotifications(withIdentifiers: ids)
      // iOS removes them a moment after that call returns: wait for it before saying it's done.
      if let done { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: done) }
    }
  }

  // A chat read on another device (the PC app, the website, another iPhone or iPad): the server sends a push iOS
  // doesn't show, naming the chats (`read`, see the server's push.mjs), and their pushes leave Notification Centre
  // here too. iOS wakes the app for it in the background ("remote-notification" in Info.plist), but not an app that
  // was swiped away in the app switcher: opening the app clears them then (lib/alerts.dart).
  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    guard let targets = userInfo["read"] as? [String], !targets.isEmpty else {
      completionHandler(.noData)
      return
    }
    AppDelegate.clearPushes(targets) { completionHandler(.newData) }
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
    let info = response.notification.request.content.userInfo
    if let base = info["target"] as? String {
      let target: String
      if base.hasPrefix("group:"), let channel = info["channelId"] as? String, let message = info["messageId"] as? String {
        target = "\(base):\(channel):\(message)"
      } else {
        target = base
      }
      pendingTarget = target
      pushChannel?.invokeMethod("opened", arguments: target) { [weak self] answer in
        // Dart has it (it opens the chat once your chats have loaded).
        if let taken = answer as? Bool, taken, self?.pendingTarget == target { self?.pendingTarget = nil }
      }
    }
    completionHandler()
  }
}

/// The falling snow on the iPhone and iPad, drawn by iOS itself in a see-through view over the app
/// (lib/ui/snowfall.dart sets it through the "destinova/snow" channel). Drawn by Flutter, every snow frame redrew the
/// whole screen (with its blurs): that is what made the snow dear on a phone. Here each flake is a small layer that
/// iOS moves by itself (Core Animation), so the app does no work while it snows.
///
/// The same flakes as the Flutter snow (four layers, far to near). It never takes touches.
final class SnowOverlay: UIView {
  private static var shared: SnowOverlay?

  private struct Kind {
    let count: Double
    let radius: CGFloat
    let opacity: Float
    let speed: CGFloat  // points a second
  }
  private static let kinds = [
    Kind(count: 34, radius: 1.1, opacity: 0.32, speed: 18), Kind(count: 24, radius: 1.7, opacity: 0.45, speed: 28),
    Kind(count: 12, radius: 2.5, opacity: 0.6, speed: 40), Kind(count: 5, radius: 3.6, opacity: 0.5, speed: 58),
  ]

  private var amount = 1.0
  private var flakeSize: CGFloat = 1
  private var speed: CGFloat = 1
  private var quality = "medium"
  private var falling = true
  private var shields: [CGRect] = []
  private var builtFor = CGSize.zero
  private let flakes = CALayer()

  /// "set" from Dart: on, amount, size, speed, quality, falling, and shields (where no snow shows: four numbers each).
  static func apply(_ args: [String: Any]) {
    guard args["on"] as? Bool == true else {
      shared?.removeFromSuperview()
      shared = nil
      return
    }
    if shared == nil {
      // The app's own window (the one Flutter draws in), as in didFinishLaunching above.
      let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
      guard let window = windows.first(where: { $0.rootViewController is FlutterViewController }) else { return }
      let view = SnowOverlay(frame: window.bounds)
      view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      view.isUserInteractionEnabled = false
      view.backgroundColor = .clear
      view.layer.addSublayer(view.flakes)
      window.addSubview(view)
      // iOS takes a layer's animations away while the app is in the background: put the snow back on return.
      NotificationCenter.default.addObserver(
        view, selector: #selector(rebuild), name: UIApplication.didBecomeActiveNotification, object: nil)
      shared = view
    }
    shared?.update(args)
  }

  private func update(_ args: [String: Any]) {
    let newAmount = (args["amount"] as? NSNumber)?.doubleValue ?? 1
    let newSize = CGFloat((args["size"] as? NSNumber)?.doubleValue ?? 1)
    let newSpeed = CGFloat((args["speed"] as? NSNumber)?.doubleValue ?? 1)
    let newQuality = args["quality"] as? String ?? "medium"
    let newFalling = args["falling"] as? Bool ?? true
    let numbers = (args["shields"] as? [NSNumber] ?? []).map { CGFloat($0.doubleValue) }
    var newShields: [CGRect] = []
    var i = 0
    while i + 3 < numbers.count {
      newShields.append(
        CGRect(x: numbers[i], y: numbers[i + 1], width: numbers[i + 2] - numbers[i], height: numbers[i + 3] - numbers[i + 1]))
      i += 4
    }
    let changed =
      newAmount != amount || newSize != flakeSize || newSpeed != speed || newQuality != quality || newFalling != falling
    amount = newAmount
    flakeSize = newSize
    speed = newSpeed
    quality = newQuality
    if newShields != shields {
      shields = newShields
      applyShields()
    }
    if newFalling != falling {
      falling = newFalling
      if falling {
        rebuild()
        UIView.animate(withDuration: 1.5) { self.alpha = 1 }
      } else {
        // A phone left alone: the snow fades out and stops, so nothing on the screen moves.
        UIView.animate(withDuration: 3, animations: { self.alpha = 0 }) { _ in
          if !self.falling { self.clear() }
        }
      }
    } else if changed || builtFor != bounds.size {
      rebuild()
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if builtFor != bounds.size {
      rebuild()
      applyShields()
    }
  }

  private func clear() {
    flakes.sublayers?.forEach { $0.removeFromSuperlayer() }
  }

  private func applyShields() {
    if shields.isEmpty {
      layer.mask = nil
      return
    }
    let path = UIBezierPath(rect: bounds)
    for shield in shields { path.append(UIBezierPath(rect: shield)) }
    let mask = CAShapeLayer()
    mask.frame = bounds
    mask.fillRule = .evenOdd
    mask.path = path.cgPath
    layer.mask = mask
  }

  @objc private func rebuild() {
    builtFor = bounds.size
    let width = bounds.width
    let height = bounds.height
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    clear()
    flakes.frame = bounds
    if falling && width > 0 && height > 0 {
      let now = CACurrentMediaTime()
      for (index, kind) in SnowOverlay.kinds.enumerated() {
        if index == SnowOverlay.kinds.count - 1 && quality != "high" { continue }
        let share = quality == "low" ? 0.5 : 1.0
        let count = min(Int((kind.count * 3).rounded(.up)), max(1, Int((kind.count * amount * share).rounded())))
        let radius = kind.radius * flakeSize
        for _ in 0..<count {
          let flake = CALayer()
          flake.bounds = CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2)
          flake.cornerRadius = radius
          flake.backgroundColor = UIColor.white.cgColor
          flake.opacity = kind.opacity
          let x = CGFloat.random(in: 0...width)
          flake.position = CGPoint(x: x, y: -20)  // out of sight when not animated
          // Falling: top to bottom at this flake's speed, over and over, each starting somewhere along the way.
          let fall = CABasicAnimation(keyPath: "position.y")
          fall.fromValue = -10
          fall.toValue = height + 10
          fall.duration = CFTimeInterval((height + 20) / (kind.speed * speed * CGFloat.random(in: 0.8...1.25)))
          fall.repeatCount = .infinity
          fall.beginTime = now - CFTimeInterval.random(in: 0...fall.duration)
          // Swaying from side to side.
          let sway = CABasicAnimation(keyPath: "position.x")
          sway.fromValue = x - 14
          sway.toValue = x + 14
          sway.duration = CFTimeInterval.random(in: 2.6...7.8)
          sway.autoreverses = true
          sway.repeatCount = .infinity
          sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          sway.beginTime = now - CFTimeInterval.random(in: 0...sway.duration)
          if #available(iOS 15.0, *) {
            // Asks iOS to move the snow 30 times a second (60 at high quality) rather than at the screen's full rate.
            let top: Float = quality == "high" ? 60 : 30
            let rate = CAFrameRateRange(minimum: quality == "low" ? 15 : 20, maximum: top, preferred: top)
            fall.preferredFrameRateRange = rate
            sway.preferredFrameRateRange = rate
          }
          flake.add(fall, forKey: "fall")
          flake.add(sway, forKey: "sway")
          flakes.addSublayer(flake)
        }
      }
    }
    CATransaction.commit()
  }
}

/// Streaming the screen to Twitch, YouTube or another RTMP server (lib/stream_out.dart). The screen extension does the
/// streaming (StreamOut in Broadcast/SampleHandler.swift); the app tells it where to, in a file in the shared app
/// group, and opens iOS's Start Broadcast sheet. A broadcast started within two minutes of that is a stream, any other
/// is a screen shared in a call. What the stream is doing comes back in a second file, read here for Dart.
enum StreamOutBridge {
  private static let group = "group.com.destinovacall.app"
  private static var channel: FlutterMethodChannel?
  private static var picker: RPSystemBroadcastPickerView?
  private static var authSession: ASWebAuthenticationSession?

  private static func file(_ name: String) -> URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent(name)
  }

  // The host app owns the folder visible in Files. Only move completed movies.
  private static let imports = DispatchQueue(label: "com.destinovacall.app.importClips", qos: .utility)
  private static func importClips() {
    imports.async {
      let fm = FileManager.default
      guard let folder = file("ComparisonClips"),
            let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
            let documents = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
      for url in files where url.pathExtension == "mov" {
        let destination = documents.appendingPathComponent(url.lastPathComponent)
        try? fm.moveItem(at: url, to: destination)
      }
    }
  }

  static func start(messenger: FlutterBinaryMessenger) {
    importClips()
    ReplayExport.refresh()
    NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { _ in importClips(); ReplayExport.refresh() }
    let channel = FlutterMethodChannel(name: "destinova/stream", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "start":
        // Answers "armed": the stream itself starts when the person taps Start Broadcast.
        guard var map = call.arguments as? [String: Any], let config = file("stream_out.json") else {
          result("error: the shared folder is missing")
          return
        }
        if let scene = file("stream_scene.plist") { try? FileManager.default.removeItem(at: scene) }
        if let link = file("phone_link.json") { try? FileManager.default.removeItem(at: link) }
        map["armedAt"] = Date().timeIntervalSince1970
        map["session"] = UUID().uuidString
        // The layout's picture and the "Powered by Destinova" badge (lib/stream_overlay.dart) go in their own files,
        // for the extension to lay over the screen.
        // Snapshot each distinct file once. Keep large GIFs and clips out of Flutter's start message.
        let media = config.deletingLastPathComponent().appendingPathComponent("stream_alerts", isDirectory: true)
        do {
          let manager = FileManager.default
          if manager.fileExists(atPath: media.path) { try manager.removeItem(at: media) }
          if var alerts = map["alerts"] as? [String: Any], var profiles = alerts["profiles"] as? [String: [String: Any]] {
            let support = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            try manager.createDirectory(at: media, withIntermediateDirectories: true)
            for (key, var profile) in profiles {
              for field in ["image", "audio"] {
                guard let name = profile[field] as? String else { continue }
                let original: URL
                var snapshot = name
                if name == "ping.wav" {
                  let asset = FlutterDartProject.lookupKey(forAsset: "assets/sounds/ping.wav")
                  guard let path = Bundle.main.path(forResource: asset, ofType: nil) else { throw CocoaError(.fileNoSuchFile) }
                  original = URL(fileURLWithPath: path)
                } else {
                  guard name.hasPrefix("stream_alert"), !name.contains("/") else { throw CocoaError(.fileReadInvalidFileName) }
                  original = support.appendingPathComponent(name)
                  if field == "audio" {
                    guard let ext = profile["ext"] as? String, ["mp3", "wav", "m4a"].contains(ext) else {
                      throw CocoaError(.fileReadInvalidFileName)
                    }
                    snapshot += "." + ext
                  }
                }
                let target = media.appendingPathComponent(snapshot)
                if !manager.fileExists(atPath: target.path) {
                  try manager.copyItem(at: original, to: target)
                  if field == "audio" { _ = try AVAudioFile(forReading: target) }
                }
                profile[field] = snapshot
              }
              profiles[key] = profile
            }
            alerts["profiles"] = profiles
            map["alerts"] = alerts
          }
        } catch {
          result("error: Couldn’t prepare alert media. Check the images and sounds in Alerts.")
          return
        }
        for name in ["overlay", "badge", "verticalOverlay", "verticalBadge"] {
          guard let target = file("stream_\(name).png") else { continue }
          try? FileManager.default.removeItem(at: target)
          if let png = map[name] as? FlutterStandardTypedData, (try? png.data.write(to: target, options: .atomic)) != nil {
            map[name] = "stream_\(name).png"
          } else {
            map.removeValue(forKey: name)
            map.removeValue(forKey: "\(name)Rect")
          }
        }
        if let status = file("stream_out_status.json") { try? FileManager.default.removeItem(at: status) }
        do {
          try JSONSerialization.data(withJSONObject: map).write(to: config, options: .atomic)
        } catch {
          result("error: \(error.localizedDescription)")
          return
        }
        ReplayExport.arm(map)
        showPicker(microphone: map["micButton"] as? Bool ?? false)
        result("armed")
      case "linkStart":
        // "Connect to PC" (lib/phone_link.dart): {key, screen, sound}. Answers "armed"; the extension waits for the
        // PC once the person taps Start Broadcast (PhoneLink in Broadcast/SampleHandler.swift).
        guard var map = call.arguments as? [String: Any], let config = file("phone_link.json") else {
          return result("error: the shared folder is missing")
        }
        map["armedAt"] = Date().timeIntervalSince1970
        // Not a stream to Twitch or YouTube asked for earlier.
        if let other = file("stream_out.json") { try? FileManager.default.removeItem(at: other) }
        if let status = file("phone_link_status.json") { try? FileManager.default.removeItem(at: status) }
        do {
          try JSONSerialization.data(withJSONObject: map).write(to: config, options: .atomic)
        } catch {
          return result("error: \(error.localizedDescription)")
        }
        showPicker(microphone: false)
        result("armed")
      case "linkStatus":
        // {state: waiting, connected or off, at, route?, error?}, or nil before it has started.
        if let status = file("phone_link_status.json"), let data = try? Data(contentsOf: status),
           let map = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
          result(map)
        } else {
          result(nil)
        }
      case "linkStop":
        if let config = file("phone_link.json") { try? FileManager.default.removeItem(at: config) }
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: "iOS_BroadcastRequestStop" as CFString), nil, nil, true)
        result(nil)
      case "scene":
        // Publish camera settings and PNG together so a frame never mixes two scenes.
        guard var map = call.arguments as? [String: Any], let target = file("stream_scene.plist") else {
          return result(FlutterError(code: "scene", message: "Missing scene or shared folder", details: nil))
        }
        if let png = map["overlay"] as? FlutterStandardTypedData { map["overlay"] = png.data }
        do {
          try PropertyListSerialization.data(fromPropertyList: map, format: .binary, options: 0)
            .write(to: target, options: .atomic)
          result(nil)
        } catch {
          result(FlutterError(code: "scene", message: error.localizedDescription, details: nil))
        }
      case "webAuth":
        // Signing in with Twitch (lib/twitch_sign_in.dart): iOS's sign-in sheet, closed when the page goes to an
        // address with [scheme]. Answers that address, or nil when cancelled.
        guard let args = call.arguments as? [String: Any], let text = args["url"] as? String, let url = URL(string: text),
              let scheme = args["scheme"] as? String else { return result(nil) }
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { callback, _ in
          DispatchQueue.main.async {
            authSession = nil
            result(callback?.absoluteString)
          }
        }
        session.presentationContextProvider = AuthWindow.shared
        session.prefersEphemeralWebBrowserSession = false
        authSession = session
        if !session.start() {
          authSession = nil
          result(nil)
        }
      case "snapshotWeb":
        // A web page in the stream's layout (lib/stream_overlay.dart): drawn once, see-through where the page is,
        // as a PNG. The stream itself can't run a browser (iOS gives it about 50 MB), so it shows this picture.
        guard let args = call.arguments as? [String: Any], let text = args["url"] as? String, let url = URL(string: text),
              let width = (args["width"] as? NSNumber)?.intValue, let height = (args["height"] as? NSNumber)?.intValue
        else { return result(nil) }
        WebSnapshot.take(url: url, width: width, height: height) { png in result(png.map { FlutterStandardTypedData(bytes: $0) }) }
      case "replayPhotos":
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { permission in
          DispatchQueue.main.async { result(permission == .authorized) }
        }
      case "saveReplay":
        result(ReplayRequest.save())
      case "replayExport":
        ReplayExport.refresh()
        result(ReplayExport.message())
      case "stats":
        // The last stream's readings (the extension's stream_stats.txt), for the performance report.
        result(file("stream_stats.txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) })
      case "levels":
        // Your voice's and the phone's sound's volume on the stream (read by the extension every two seconds).
        if let map = call.arguments as? [String: Any], let target = file("stream_levels.json"),
           let data = try? JSONSerialization.data(withJSONObject: map) {
          try? data.write(to: target, options: .atomic)
        }
        result(nil)
      case "testAlert":
        if let target = file("stream_alert_test") {
          try? (call.arguments as? String ?? "").write(to: target, atomically: true, encoding: .utf8)
        }
        // A made-up pop-up on the stream (StreamAlerts in the extension listens for this).
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: "com.destinovacall.app.streamAlertTest" as CFString), nil, nil, true)
        result(nil)
      case "screenWatched":
        // Whether anybody sees your shared screen in the call (lib/screen_viewers.dart), for the extension
        // (SampleHandler.listenForViewers).
        let watched = call.arguments as? Bool ?? true
        let name = watched ? "com.destinovacall.app.screenWatched" : "com.destinovacall.app.screenUnwatched"
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: name as CFString), nil, nil, true)
        result(nil)
      case "disarm":
        ReplayExport.disarm()
        if let config = file("stream_out.json") { try? FileManager.default.removeItem(at: config) }
        result(nil)
      case "stop":
        if let config = file("stream_out.json") { try? FileManager.default.removeItem(at: config) }
        // The extension listens for this (LiveKit's name for "stop the broadcast").
        CFNotificationCenterPostNotification(
          CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(rawValue: "iOS_BroadcastRequestStop" as CFString), nil, nil, true)
        result(nil)
      case "status":
        let status = ReplayRequest.readStatus()
        ReplayExport.refresh(status: status)
        if let map = status {
          if map["clip"] != nil { importClips() }
          result(map.merging(["exportStatus": ReplayExport.message()]) { _, current in current })
        } else {
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// iOS's Start Broadcast sheet for the screen extension, with its microphone button when [microphone].
  private static func showPicker(microphone: Bool) {
    let view = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
    view.preferredExtension = Bundle.main.object(forInfoDictionaryKey: "RTCScreenSharingExtension") as? String
    view.showsMicrophoneButton = microphone
    picker = view
    guard let button = view.subviews.compactMap({ $0 as? UIButton }).first else { return }
    button.sendActions(for: .touchUpInside)
  }
}

/// The window iOS's sign-in sheet shows over (StreamOutBridge's "webAuth").
final class AuthWindow: NSObject, ASWebAuthenticationPresentationContextProviding {
  static let shared = AuthWindow()

  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first ?? ASPresentationAnchor()
  }
}

/// Draws a web page (a stream overlay from OBS-style tools: alerts boxes, banners, goals) into a see-through PNG, with
/// a hidden web view at the stream's size. Waits for the page to load and a moment more for it to draw.
final class WebSnapshot: NSObject, WKNavigationDelegate {
  private static var running: [WebSnapshot] = []
  private let view: WKWebView
  private let done: (Data?) -> Void
  private var finished = false

  static func take(url: URL, width: Int, height: Int, done: @escaping (Data?) -> Void) {
    let snap = WebSnapshot(width: width, height: height, done: done)
    running.append(snap)
    snap.view.load(URLRequest(url: url, timeoutInterval: 15))
    // A page that never finishes loading: take what's there.
    DispatchQueue.main.asyncAfter(deadline: .now() + 12) { snap.capture() }
  }

  private init(width: Int, height: Int, done: @escaping (Data?) -> Void) {
    let config = WKWebViewConfiguration()
    config.mediaTypesRequiringUserActionForPlayback = .all
    config.websiteDataStore = .nonPersistent()
    // The page is laid out at the stream's size in CSS pixels (as OBS does), drawn at 1x.
    view = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: height), configuration: config)
    view.isOpaque = false
    view.backgroundColor = .clear
    view.scrollView.backgroundColor = .clear
    view.scrollView.isScrollEnabled = false
    view.alpha = 0.01 // in a window, so it draws, but not seen
    view.isUserInteractionEnabled = false
    self.done = done
    super.init()
    view.navigationDelegate = self
    let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }.first { $0.isKeyWindow }
    window?.insertSubview(view, at: 0)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    // Overlays often draw with JavaScript after loading.
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.capture() }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    finish(nil)
  }

  private func capture() {
    guard !finished else { return }
    let config = WKSnapshotConfiguration()
    config.rect = view.bounds
    config.snapshotWidth = NSNumber(value: Double(view.bounds.width))
    config.afterScreenUpdates = true
    view.takeSnapshot(with: config) { [weak self] image, _ in
      guard let image = image else { self?.finish(nil); return }
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = false
      let png = UIGraphicsImageRenderer(size: self?.view.bounds.size ?? image.size, format: format).pngData { _ in
        image.draw(in: CGRect(origin: .zero, size: self?.view.bounds.size ?? image.size))
      }
      self?.finish(png)
    }
  }

  private func finish(_ png: Data?) {
    guard !finished else { return }
    finished = true
    view.stopLoading()
    view.removeFromSuperview()
    done(png)
    WebSnapshot.running.removeAll { $0 === self }
  }
}

/// How often and how long the app's main thread is busy at a stretch, for the performance report: Flutter's frames, but
/// also touches, the keyboard and what plugins do there, which Flutter's own times leave out. iOS says when the thread
/// wakes up and when it goes back to sleep, and only the time is looked at then. Asking starts it, and it ends by
/// itself once nothing was asked for ten seconds.
private final class BusyWatch {
  static let shared = BusyWatch()
  private var observer: CFRunLoopObserver?
  private var asked: TimeInterval = 0
  private var woke: TimeInterval?
  private var times = 0
  private var longest: TimeInterval = 0

  /// How many stretches of more than 8 ms (one picture on a 120 Hz screen) there were since the last question, and the
  /// longest in ms.
  func take() -> (times: Int, longestMs: Double) {
    asked = ProcessInfo.processInfo.systemUptime
    let seen = (times: times, longestMs: longest * 1000)
    times = 0
    longest = 0
    if observer == nil {
      woke = nil
      let events: CFRunLoopActivity = [.afterWaiting, .beforeWaiting]
      // Last in line, so what iOS itself does before the thread sleeps (showing the picture) counts too.
      observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, events.rawValue, true, CFIndex.max) {
        [weak self] _, event in self?.saw(event)
      }
      CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
    return seen
  }

  private func saw(_ event: CFRunLoopActivity) {
    let now = ProcessInfo.processInfo.systemUptime
    guard event.contains(.beforeWaiting) else {
      woke = now
      return
    }
    if let since = woke, now - since > 0.008 {
      times += 1
      longest = max(longest, now - since)
    }
    woke = nil
    if now - asked > 10 {
      CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
      observer = nil
      times = 0
      longest = 0
    }
  }
}
