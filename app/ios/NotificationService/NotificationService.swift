// Opens an encrypted DM or group chat message in its push notification, so it shows the words instead of
// "New message". iOS runs this for a push the server marks `mutable-content`, before showing it. The server can't read
// the message; it sends it scrambled (`e.m`) with the conversation's key locked for you (`e.k`), and this opens both
// with your private key, from the device-only Keychain after first unlock.
// The same steps as lib/e2ee.dart: X25519 + HKDF-SHA256 for the key, AES-256-GCM bound to the conversation for the words.
// Anything that doesn't open leaves the push as the server sent it.
//
// It also shows who sent it the way iOS shows messages (a "communication notification"): the sender's profile picture,
// big, with the app's logo in its corner. The push says who (`f.u`) and gives a signed link to their picture (`f.p`,
// on this build's server, `DestinovaServer` in Info.plist); iOS draws the rest. That needs Communication Notifications
// on the app's ID (IPHONE_SETUP.md, step 3e); without it, or without a picture, the push shows as before.
import CryptoKit
import Security
import Intents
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
    guard let from = request.content.userInfo["f"] as? [String: Any], let username = from["u"] as? String else {
      finish(content)
      return
    }
    Self.picture(from["p"] as? String) { image in
      DispatchQueue.main.async { self.finish(Self.fromSender(content, username: username, image: image)) }
    }
  }

  private func finish(_ content: UNNotificationContent) {
    deliver?(content)
    deliver = nil
  }

  override func serviceExtensionTimeWillExpire() {
    DispatchQueue.main.async {
      if let deliver = self.deliver, let content = self.content { deliver(content) }
      self.deliver = nil
    }
  }

  static let appGroup = "group.com.destinovacall.app"

  /// The sender's picture from the push's signed link; nil if there's none or it doesn't come within a few seconds.
  static func picture(_ path: String?, done: @escaping (INImage?) -> Void) {
    guard let path, path.hasPrefix("/"),
      let server = Bundle.main.object(forInfoDictionaryKey: "DestinovaServer") as? String,
      let url = URL(string: server + path)
    else { return done(nil) }
    var request = URLRequest(url: url)
    request.timeoutInterval = 8
    URLSession.shared.dataTask(with: request) { data, response, _ in
      guard let data, !data.isEmpty, (response as? HTTPURLResponse)?.statusCode == 200 else { return done(nil) }
      done(INImage(imageData: data))
    }.resume()
  }

  /// [content] as a message from [username] (its title is their name): iOS shows their picture with the app's logo in
  /// its corner. Group chats and server mentions too, so it's always the sender's picture; their subtitle (the chat's
  /// name, or the server and channel) stays.
  static func fromSender(_ content: UNMutableNotificationContent, username: String, image: INImage?)
    -> UNNotificationContent
  {
    let sender = INPerson(
      personHandle: INPersonHandle(value: username, type: .unknown), nameComponents: nil,
      displayName: content.title, image: image, contactIdentifier: nil, customIdentifier: username)
    // iOS rebuilds the heading from the intent. Only one-to-one DMs have no conversation name.
    let group = content.subtitle.isEmpty ? nil : INSpeakableString(spokenPhrase: content.subtitle)
    let intent = INSendMessageIntent(
      recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body, speakableGroupName: group,
      conversationIdentifier: content.threadIdentifier, serviceName: nil, sender: sender, attachments: nil)
    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .incoming
    interaction.donate(completion: nil)
    do {
      return try content.updating(from: intent)
    } catch {
      return content
    }
  }

  private static func keyPair() -> [String: String]? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrAccessGroup as String: appGroup,
      kSecAttrService as String: "Destinova.encryption",
      kSecAttrAccount as String: "e2ee.key",
      kSecReturnData as String: true,
      kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
    ]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data else { return nil }
    return try? JSONDecoder().decode([String: String].self, from: data)
  }

  static func open(_ info: [AnyHashable: Any]) -> String? {
    guard let e = info["e"] as? [String: Any],
      let chat = e["c"] as? String,
      let message = (e["m"] as? String).flatMap({ Data(base64Encoded: $0) }),
      let locked = (e["k"] as? String).flatMap({ Data(base64Encoded: $0) }),
      locked.count > 32 + 28, message.count >= 28,
      let shared = keyPair(),
      let mine = shared["private"].flatMap({ Data(base64Encoded: $0) }),
      let myPublic = shared["public"].flatMap({ Data(base64Encoded: $0) })
    else { return nil }
    do {
      let me = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: mine)
      guard me.publicKey.rawRepresentation == myPublic else { return nil }
      let oneTime = Data(locked.prefix(32))
      let secret = try me.sharedSecretFromKeyAgreement(with: Curve25519.KeyAgreement.PublicKey(rawRepresentation: oneTime))
      let lock = secret.hkdfDerivedSymmetricKey(
        using: SHA256.self, salt: oneTime + myPublic, sharedInfo: Data("destinova chat key".utf8), outputByteCount: 32)
      let chatKey = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(locked.dropFirst(32))), using: lock)
      let opened = try AES.GCM.open(
        AES.GCM.SealedBox(combined: message), using: SymmetricKey(data: chatKey),
        authenticating: Data("destinova:\(chat)".utf8))
      guard let text = String(data: opened, encoding: .utf8) else { return nil }
      if text.hasPrefix("\u{2063}") { return nil } // older clients' attachment fallback
      let plain = tidy(text)
      if plain.isEmpty { return nil }  // only a picture or video: the server's "📷 Sent an image" stays
      return isGifLink(plain) ? "📷 Sent a GIF" : plain
    } catch {
      return nil
    }
  }

  /// Whether [text] is only a link to a GIF (the GIF picker's, or any GIPHY, Tenor or .gif link), as isLoneGifLink in
  /// the app's gif_picker.dart: its push says "Sent a GIF", not the link.
  static func isGifLink(_ text: String) -> Bool {
    text.range(
      of: "^https?://(?:[^\\s/]+/[^\\s?#]*\\.gif(?:[?#]\\S*)?|(?:www\\.)?giphy\\.com/(?:gifs|stickers)/\\S+"
        + "|(?:media\\d*|i)\\.giphy\\.com/\\S+|(?:www\\.)?tenor\\.com/(?:[a-z]{2}(?:-[a-z]{2})?/)?view/\\S+)$",
      options: [.regularExpression, .caseInsensitive]) != nil
  }

  // As the server does for unencrypted messages (app.mjs pushMessage): custom emoji as :name:, no markdown marks.
  static func tidy(_ text: String) -> String {
    var s = text.replacingOccurrences(
      of: "<:([A-Za-z0-9_]{2,32}):[A-Za-z0-9-]{8,64}>", with: ":$1:", options: .regularExpression)
    s = s.replacingOccurrences(of: "(\\*\\*|__|~~|\\|\\||`)", with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return s.count > 120 ? String(s.prefix(120)) + "…" : s
  }
}
