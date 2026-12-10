import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  /// The closed window, kept until the app quits: the Flutter engine lives in it, and it has to keep running to hang up.
  private static var closing: UIWindow?

  /// The app's window was closed: swiped away in the app switcher, or iPadOS closed it to free memory. The Flutter
  /// engine would go with it, but a call's audio kept the app running without it (and its WebRTC add-on crashed on the
  /// way out). Instead the call is left properly (lib/main.dart, hangUpOnExit), so no one keeps hearing or seeing you
  /// in the room and the microphone and memory are let go, and then the app quits.
  override func sceneDidDisconnect(_ scene: UIScene) {
    SceneDelegate.closing = window
    super.sceneDidDisconnect(scene)
    var done = false
    let quit = {
      if done { return }
      done = true
      exit(0)
    }
    // At most a few seconds, whether or not Dart answers.
    DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: quit)
    guard let channel = AppDelegate.closingChannel else { return quit() }
    channel.invokeMethod("closing", arguments: nil) { _ in quit() }
  }
}
