import Foundation

/// The Olm steps, through the Rust C API (rust/include/sis_crypto.h). Each call works on copies and saves nothing.
final class RustPeekDecryptor: PeekDecryptor {
  private(set) var content: String?

  func prekeySessionId(ct: String) -> String? { run { out, cap, len in sis_peek_prekey_session_id(ct, 0, out, cap, len) } }

  func decrypt(sessionPickle: String, pickleKey: [UInt8], conversationId: String, messageId: String, ct: String, olmType: Int32) -> String? {
    pickleKey.withUnsafeBufferPointer { key in
      opened(messageId) { out, cap, len in sis_peek_session(key.baseAddress, key.count, sessionPickle, messageId, conversationId, ct, olmType, out, cap, len) }
    }
  }

  func decryptReaction(sessionPickle: String, pickleKey: [UInt8], messageId: String, reactorId: String, ct: String, olmType: Int32) -> String? {
    pickleKey.withUnsafeBufferPointer { key in
      run { out, cap, len in sis_peek_reaction_session(key.baseAddress, key.count, sessionPickle, messageId, reactorId, ct, olmType, out, cap, len) }
    }
  }

  func decryptInbound(accountPickle: String, pickleKey: [UInt8], identityKey: String, conversationId: String, messageId: String, ct: String) -> String? {
    pickleKey.withUnsafeBufferPointer { key in
      opened(messageId) { out, cap, len in sis_peek_inbound(key.baseAddress, key.count, accountPickle, identityKey, messageId, conversationId, ct, 0, out, cap, len) }
    }
  }

  func decryptGroup(stored: String, pickleKey: [UInt8], conversationId: String, senderId: String, messageId: String, reactorId: String?, ct: String) -> String? {
    pickleKey.withUnsafeBufferPointer { key in
      opened(messageId) { out, cap, len in sis_peek_group(key.baseAddress, key.count, stored, conversationId, senderId, messageId, reactorId, ct, out, cap, len) }
    }
  }

  func groupKey(pickle: String, identityKey: String?, pickleKey: [UInt8], conversationId: String, senderId: String, ct: String, keyCt: String, olmType: Int32) -> String? {
    pickleKey.withUnsafeBufferPointer { key in
      run { out, cap, len in sis_peek_group_key(key.baseAddress, key.count, pickle, identityKey, conversationId, senderId, ct, keyCt, olmType, out, cap, len) }
    }
  }

  /// A decrypt call: a text comes back as it is (code 0), any other kind as its envelope (code 7), kept in [content] and answered with its words.
  private func opened(_ messageId: String, _ body: (UnsafeMutablePointer<UInt8>, Int, UnsafeMutablePointer<Int>) -> Int32) -> String? {
    content = nil
    var code: Int32 = 0
    let result = run(accepting: 7) { out, cap, len in
      code = body(out, cap, len)
      return code
    }
    guard code == 7, let envelope = result else { return result }
    content = envelope
    return words(content: envelope, messageId: messageId)
  }

  func words(content: String, messageId: String) -> String? {
    // Same language rule as the fallback text in NotificationService.swift.
    let turkish: Int32 = (Locale.preferredLanguages.first?.hasPrefix("tr") ?? false) ? 1 : 0
    return run { out, cap, len in sis_notice_text(content, messageId, turkish, out, cap, len) }
  }

  /// Opens the locked small picture [sealed] in memory with the key inside [content] (see PeekOpened.content); nil when it does not open. video: it is a video's cover.
  static func picture(content: String, messageId: String, sealed: Data) -> (picture: Data, video: Bool)? {
    guard !sealed.isEmpty else { return nil }
    var out = Data(count: sealed.count)
    let capacity = out.count
    var length = 0
    var video: Int32 = 0
    let code = out.withUnsafeMutableBytes { o in
      sealed.withUnsafeBytes { s in
        sis_notice_picture(content, messageId, s.bindMemory(to: UInt8.self).baseAddress, s.count, o.bindMemory(to: UInt8.self).baseAddress, capacity, &length, &video)
      }
    }
    guard code == 0, length <= capacity else { return nil }
    return (out.prefix(length), video == 1)
  }

  /// Runs one C call with a 16 KiB output buffer; the buffer is zeroed before it is freed, whatever the result.
  private func run(accepting other: Int32 = 0, _ body: (UnsafeMutablePointer<UInt8>, Int, UnsafeMutablePointer<Int>) -> Int32) -> String? {
    var out = [UInt8](repeating: 0, count: 16384)
    var length = 0
    let code = out.withUnsafeMutableBufferPointer { buf in body(buf.baseAddress!, buf.count, &length) }
    defer { out.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
    guard code == 0 || code == other, length <= out.count else { return nil }
    return String(decoding: out[0..<length], as: UTF8.self)
  }
}

/// Reads what a push needs from the app's encrypted store (PeekStore.c): read-only, small cache, nil when it cannot be read.
enum PeekStoreReader {
  /// How a save marks the chat: not at all (a readable push), as a private one-to-one chat, or as a locked group.
  enum Mark { case none, privateChat, group }

  /// Saves an opened message into push_inbox through PeekStore.c (read-write, one short transaction, connection closed before it returns; [mark] also marks the chat). Returns the C code: 0 saved, 1 old schema, 2 busy, 3 skipped, 4 other error. Never throws, never creates a file or table.
  static func save(path: String, keyHex: String, conversationId: String, messageId: String, peerUserId: String, body: String, content: String? = nil, sealed: String, receivedAtMicros: Int64, mark: Mark) -> Int32 {
    switch mark {
    case .none: return sis_peek_save(path, keyHex, conversationId, messageId, peerUserId, body, content, sealed, receivedAtMicros)
    case .privateChat: return sis_peek_save_private(path, keyHex, conversationId, messageId, peerUserId, body, content, sealed, receivedAtMicros)
    case .group: return sis_peek_save_group(path, keyHex, conversationId, messageId, peerUserId, body, content, sealed, receivedAtMicros)
    }
  }

  static func read(path: String, keyHex: String, conversationId: String, messageId: String, senderKey: String?, senderId: String?, groupSession: String? = nil) -> PeekData? {
    var rows = SisPeekRows()
    defer { sis_peek_free(&rows) }
    guard sis_peek_read(path, keyHex, conversationId, messageId, senderKey, senderId, groupSession, &rows) == 0 else { return nil }

    var sessions: [PeekSessionRow] = []
    for i in 0..<Int(rows.session_count) {
      guard let id = text(rows.session_ids?[i]),
            let peer = text(rows.session_peer_ids?[i]),
            let key = text(rows.session_identity_keys?[i]),
            let pickle = text(rows.session_pickles?[i]) else { continue }
      sessions.append(PeekSessionRow(sessionId: id, peerUserId: peer, identityKey: key, pickle: pickle))
    }
    return PeekData(ownerId: text(rows.owner_id), peerUserId: text(rows.peer_user_id), storedBody: text(rows.stored_body), account: text(rows.account), sessions: sessions, keyElsewhere: rows.key_elsewhere != nil, peerName: text(rows.peer_name), storedSenderId: text(rows.stored_sender), storedSpecial: rows.stored_special != nil, storedContent: text(rows.stored_content), groupHeld: text(rows.group_held), isGroup: rows.group_chat != nil, hasChatRow: rows.has_chat_row != 0)
  }

  private static func text(_ p: UnsafeMutablePointer<CChar>?) -> String? {
    p.map { String(cString: $0) }
  }
}
