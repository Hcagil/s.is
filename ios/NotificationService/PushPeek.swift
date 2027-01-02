import Foundation
import Security

/// Reads keys from the keychain.
enum PeekKeychain {
  static let service = "flutter_secure_storage_service"
  static let groupSuffix = ".com.esd.sis.crypto"

  /// Returns the crypto group from the keychain, or nil if not found or invalid.
  static func cryptoGroup() -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: "sis.store.key",
      kSecAttrSynchronizable as String: false,
      kSecReturnAttributes as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]

    var result: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess else { return nil }

    guard let attributes = result as? [String: Any],
          let group = attributes[kSecAttrAccessGroup as String] as? String,
          group.hasSuffix(groupSuffix) else {
      return nil
    }

    return group
  }

  /// Returns the value for an account in a keychain group, or nil if not found.
  static func value(account: String, group: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrAccessGroup as String: group,
      kSecAttrSynchronizable as String: false,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne
    ]

    var result: AnyObject?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    guard status == errSecSuccess else { return nil }

    guard let data = result as? Data,
          let value = String(data: data, encoding: .utf8) else {
      return nil
    }

    return value
  }
}

/// Handles push notification peeking.
enum PushPeek {
  static let appGroup = "group.com.esd.sis"
  static let storeFileName = "sis_store.sqlite"

  /// Extracts the text from a push notification using the given decryptor.
  static func text(for userInfo: [AnyHashable: Any], decryptor: PeekDecryptor = RustPeekDecryptor()) -> String? {
    peek(for: userInfo, decryptor: decryptor).text
  }

  /// The text of an encrypted push (nil when it cannot be opened), the chat partner's name from the phone's own copy of the chat (nil when the phone has none), and for a message that is not a text its content (see PeekOpened.content), in memory only.
  static func peek(for userInfo: [AnyHashable: Any], decryptor: PeekDecryptor = RustPeekDecryptor()) -> (text: String?, name: String?, content: String?) {
    guard let push = PeekPush(userInfo: userInfo) else { return (nil, nil, nil) }

    guard let store = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(storeFileName) else { return (nil, nil, nil) }
    guard FileManager.default.fileExists(atPath: store.path) else { return (nil, nil, nil) }

    guard let group = PeekKeychain.cryptoGroup() else { return (nil, nil, nil) }

    guard let storeKeyHex = PeekKeychain.value(account: "sis.store.key", group: group),
          let pickleHex = PeekKeychain.value(account: "sis.olm.pickle.key", group: group),
          isHex64(storeKeyHex),
          isHex64(pickleHex) else {
      return (nil, nil, nil)
    }

    var pickleKey = bytes(fromHex: pickleHex)
    defer { pickleKey.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }

    guard let data = PeekStoreReader.read(path: store.path, keyHex: storeKeyHex, conversationId: push.conversationId, messageId: push.messageId, senderKey: push.senderKey, senderId: push.senderId, groupSession: push.groupSession) else {
      return (nil, nil, nil)
    }

    let opened = PeekCore.opened(push: push, data: data, pickleKey: pickleKey, decryptor: decryptor)
    // What may be handed to the store is PeekCore.saveRow's rule; for a chat with no row the store writes only its private mark. Runs here, before the extension hands its content to the system, so the store connection is already closed.
    if let row = PeekCore.saveRow(push: push, data: data, opened: opened) {
      _ = PeekStoreReader.save(path: store.path, keyHex: storeKeyHex, conversationId: push.conversationId, messageId: push.messageId, peerUserId: row.peerUserId, body: row.body, content: opened?.content, sealed: row.sealed, receivedAtMicros: Int64(Date().timeIntervalSince1970 * 1_000_000), mark: push.olmType == 2 ? .group : .privateChat)
    }
    return (opened?.text, data.peerName, opened?.content)
  }

  /// Saves a plain push's line into push_inbox (see PeekCore.plainSave) so the app shows the real text when it opens. Only when the store's owner is the push's user_id. Best effort: any failure just saves nothing. Runs before the extension hands its content to the system.
  static func savePlain(for userInfo: [AnyHashable: Any]) {
    guard let line = PeekCore.plainSave(userInfo: userInfo),
          let store = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(storeFileName),
          FileManager.default.fileExists(atPath: store.path),
          let group = PeekKeychain.cryptoGroup(),
          let storeKeyHex = PeekKeychain.value(account: "sis.store.key", group: group),
          isHex64(storeKeyHex),
          let data = PeekStoreReader.read(path: store.path, keyHex: storeKeyHex, conversationId: line.conversationId, messageId: line.messageId, senderKey: nil, senderId: nil),
          data.ownerId == line.userId else { return }
    _ = PeekStoreReader.save(path: store.path, keyHex: storeKeyHex, conversationId: line.conversationId, messageId: line.messageId, peerUserId: line.senderId, body: line.body, sealed: PeekCore.sealedHash(line.body), receivedAtMicros: Int64(Date().timeIntervalSince1970 * 1_000_000), mark: .none)
  }

  /// Title (nil = keep the push's) and body of a reaction push (kind "reaction"); nil when the push is not a reaction.
  /// - reactor_id == user_id: generic text (an extension cannot cancel a notification).
  /// - private chat (encrypted == "true"): the real text only when PeekCore.reaction opens it from this phone's own store; title = the phone's own copy of the partner name; otherwise generic. A group's text is prefixed "Sender: " as in a plain group; a 1:1 has no prefix.
  /// - plain chat: built from e/q/qk; in a group (push has "sender") prefixed "Sender: ".
  /// Saves nothing.
  static func reactionContent(for userInfo: [AnyHashable: Any], decryptor: PeekDecryptor = RustPeekDecryptor(), turkish: Bool = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false) -> (title: String?, body: String)? {
    guard (userInfo["kind"] as? String) == "reaction" else { return nil }
    let generic = PeekCore.reactionText(emoji: nil, quote: nil, quoteKind: nil, turkish: turkish)
    if let reactor = userInfo["reactor_id"] as? String, reactor == (userInfo["user_id"] as? String) { return (nil, generic) }
    if (userInfo["encrypted"] as? String) == "true" {
      // Only a group's push has a sender.
      let sender = userInfo["sender"] as? String
      let locked = shownBody(text: generic, sender: sender)
      guard let rp = PeekReactionPush(userInfo: userInfo),
            let store = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent(storeFileName),
            FileManager.default.fileExists(atPath: store.path),
            let group = PeekKeychain.cryptoGroup(),
            let storeKeyHex = PeekKeychain.value(account: "sis.store.key", group: group),
            let pickleHex = PeekKeychain.value(account: "sis.olm.pickle.key", group: group),
            isHex64(storeKeyHex), isHex64(pickleHex) else { return (nil, locked) }
      var pickleKey = bytes(fromHex: pickleHex)
      defer { pickleKey.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
      guard let data = PeekStoreReader.read(path: store.path, keyHex: storeKeyHex, conversationId: rp.push.conversationId, messageId: rp.push.messageId, senderKey: nil, senderId: nil, groupSession: rp.push.groupSession) else { return (nil, locked) }
      let named = data.peerUserId == nil ? sender : nil
      guard let r = PeekCore.reaction(push: rp, data: data, pickleKey: pickleKey, decryptor: decryptor) else { return (data.peerName, shownBody(text: generic, sender: named)) }
      let text = PeekCore.reactionText(emoji: r.emoji, quote: r.quote, quoteKind: nil, turkish: turkish)
      return (data.peerName, shownBody(text: text, sender: named))
    }
    return (nil, PeekCore.plainReactionBody(userInfo: userInfo, turkish: turkish))
  }

  /// Formats the shown body of a notification.
  static func shownBody(text: String, sender: String?) -> String {
    let body = (sender?.isEmpty == false) ? "\(sender!): \(text)" : text
    return String(body.prefix(1000))
  }

  /// Checks if a string is a valid hex64 string.
  private static func isHex64(_ s: String) -> Bool {
    guard s.utf8.count == 64 else { return false }
    return s.utf8.allSatisfy { c in (48...57).contains(c) || (97...102).contains(c) }
  }

  /// Converts a hex string to bytes.
  private static func bytes(fromHex s: String) -> [UInt8] {
    let chars = Array(s.utf8)
    func nibble(_ c: UInt8) -> UInt8 { return c <= 57 ? c - 48 : c - 87 }
    return stride(from: 0, to: 64, by: 2).map { nibble(chars[$0]) << 4 | nibble(chars[$0 + 1]) }
  }
}
