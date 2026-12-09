import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Push notifications through Apple (lib/push.dart): the token goes to Dart, which gives it to the server; a tapped
  // push opens its chat (kept in pendingTarget until Dart has taken it, for one tapped while the app was closed).
  private var pushChannel: FlutterMethodChannel?
  private var pendingTarget: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Notifications (flutter_local_notifications): tapping one opens its chat.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // The microphone clean-up against handling noise (MicCleanup.m).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MicCleanup") {
      MicCleanup.start(messenger: registrar.messenger())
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
