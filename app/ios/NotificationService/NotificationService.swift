// Opens an encrypted DM or group chat message in its push notification, so it shows the words instead of
// "New message". iOS runs this for a push the server marks `mutable-content`, before showing it. The server can't read
// the message; it sends it scrambled (`e.m`) with the conversation's key locked for you (`e.k`), and this opens both
// with your private key, which the app keeps in the app group for it (lib/push.dart, AppDelegate "shareKey").
// The same steps as lib/e2ee.dart: X25519 + HKDF-SHA256 for the key, AES-256-GCM bound to the conversation for the words.
// Anything that doesn't open leaves the push as the server sent it.
import CryptoKit
import UserNotifications

class NotificationService: UNNotificationServiceExtension {
  private var deliver: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    deliver = contentHandler
    self.content = content
    if let words = Self.open(request.content.userInfo) { content.body = words }
    contentHandler(content)
    deliver = nil
  }

  override func serviceExtensionTimeWillExpire() {
    if let deliver, let content { deliver(content) }
    deliver = nil
  }

  static let appGroup = "group.com.destinovacall.app"

  static func open(_ info: [AnyHashable: Any]) -> String? {
    guard let e = info["e"] as? [String: Any],
      let chat = e["c"] as? String,
      let message = (e["m"] as? String).flatMap({ Data(base64Encoded: $0) }),
      let locked = (e["k"] as? String).flatMap({ Data(base64Encoded: $0) }),
      locked.count > 32 + 28, message.count >= 28,
      let shared = UserDefaults(suiteName: appGroup),
      let mine = shared.string(forKey: "e2ee.private").flatMap({ Data(base64Encoded: $0) }),
      let myPublic = shared.string(forKey: "e2ee.public").flatMap({ Data(base64Encoded: $0) })
    else { return nil }
    do {
      let me = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: mine)
      let oneTime = Data(locked.prefix(32))
      let secret = try me.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: oneTime))
      let lock = secret.hkdfDerivedSymmetricKey(
        using: SHA256.self, salt: oneTime + myPublic, sharedInfo: Data("destinova chat key".utf8), outputByteCount: 32)
      let chatKey = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(locked.dropFirst(32))), using: lock)
      let opened = try AES.GCM.open(
        AES.GCM.SealedBox(combined: message), using: SymmetricKey(data: chatKey),
        authenticating: Data("destinova:\(chat)".utf8))
      guard let text = String(data: opened, encoding: .utf8) else { return nil }
      let plain = tidy(text)
      return plain.isEmpty ? nil : plain
    } catch {
      return nil
    }
  }

  // As the server does for unencrypted messages (app.mjs pushMessage): custom emoji as :name:, no markdown marks.
  static func tidy(_ text: String) -> String {
    var s = text.replacingOccurrences(
      of: "<:([A-Za-z0-9_]{2,32}):[A-Za-z0-9-]{8,64}>", with: ":$1:", options: .regularExpression)
    s = s.replacingOccurrences(of: "(\\*\\*|__|~~|\\|\\||`)", with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return s.count > 300 ? String(s.prefix(300)) : s
  }
}
