import CryptoKit
import Foundation

/// The three Olm steps the extension needs; the real one calls the Rust C API, tests use a fake.
/// Every method returns the envelope text (for a message that is not a text its notification words, see content) or nil. Nothing is ever saved.
protocol PeekDecryptor {
  func prekeySessionId(ct: String) -> String?
  func decrypt(sessionPickle: String, pickleKey: [UInt8], messageId: String, ct: String, olmType: Int32) -> String?
  func decryptInbound(accountPickle: String, pickleKey: [UInt8], identityKey: String, messageId: String, ct: String) -> String?
  func decryptReaction(sessionPickle: String, pickleKey: [UInt8], messageId: String, reactorId: String, ct: String, olmType: Int32) -> String?
  /// The whole envelope of the message the last decrypt or decryptInbound opened when it was not a text (those return its notification words then), else nil.
  var content: String? { get }
  /// The notification words of [content], an envelope or a stored row in its shape (PeekData.storedContent); nil when it is not one of [messageId].
  func words(content: String, messageId: String) -> String?
}

extension PeekDecryptor {
  /// Default so older fakes still conform; the real decryptor overrides it.
  func decryptReaction(sessionPickle: String, pickleKey: [UInt8], messageId: String, reactorId: String, ct: String, olmType: Int32) -> String? { nil }
  var content: String? { nil }
  func words(content: String, messageId: String) -> String? { nil }
}

/// The data of an encrypted push that carries its ciphertext (FCM data keys, all strings).
struct PeekPush: Equatable {
  let messageId: String
  let conversationId: String
  let userId: String
  let ct: String
  let olmType: Int32
  let senderKey: String?
  let senderId: String?

  /// Nil when it is not encrypted ("encrypted" != "true"), a key is missing or empty, or "ot" is not "0" or "1".
  /// sk/si are optional and not shape-checked here.
  init?(userInfo: [AnyHashable: Any]) {
    guard let encrypted = userInfo["encrypted"] as? String, encrypted == "true",
          let messageId = userInfo["message_id"] as? String, !messageId.isEmpty,
          let conversationId = userInfo["conversation_id"] as? String, !conversationId.isEmpty,
          let userId = userInfo["user_id"] as? String, !userId.isEmpty,
          let ct = userInfo["ct"] as? String, !ct.isEmpty,
          let ot = userInfo["ot"] as? String, ot == "0" || ot == "1"
    else { return nil }
    self.messageId = messageId
    self.conversationId = conversationId
    self.userId = userId
    self.ct = ct
    self.olmType = ot == "1" ? 1 : 0
    self.senderKey = (userInfo["sk"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    self.senderId = (userInfo["si"] as? String).flatMap { $0.isEmpty ? nil : $0 }
  }
}

/// A reaction push of an encrypted chat: the PeekPush fields (ct, ot, ids) plus the reactor. Nil unless kind == "reaction" and reactor_id has the UUID shape.
struct PeekReactionPush: Equatable {
  let push: PeekPush
  let reactorId: String
  init?(userInfo: [AnyHashable: Any]) {
    guard (userInfo["kind"] as? String) == "reaction", let push = PeekPush(userInfo: userInfo), let reactor = userInfo["reactor_id"] as? String, PeekCore.isUuid(reactor) else { return nil }
    self.push = push
    self.reactorId = reactor
  }
}

struct PeekSessionRow: Equatable {
  let sessionId: String
  let peerUserId: String
  let identityKey: String
  let pickle: String
}

/// What was read from the store; sessions are the peer's, newest first.
struct PeekData: Equatable {
  let ownerId: String?
  let peerUserId: String?
  let storedBody: String?
  let account: String?
  let sessions: [PeekSessionRow]
  /// A stored session with the push's sender key belongs to a peer other than the push's sender id.
  var keyElsewhere = false
  /// The chat partner's display name from the phone's own copy of the chat, or nil.
  var peerName: String? = nil
  /// messages.sender_id of the stored row (storedBody), or nil.
  var storedSenderId: String? = nil
  /// True when the stored row is a poll, a contact or a shared place: its body holds a phone number or address, so a reaction alert never quotes it.
  var storedSpecial = false
  /// The stored row in the shape of its envelope when it is not a text (a photo, a place...), or nil.
  var storedContent: String? = nil
}

/// A text a push opened, and whether it may be saved into push_inbox: opened by a stored session, or by an inbound session built with a stored peer key or with the push's own sender key after the shape, peer and key checks (first contact). Only an already stored body never qualifies.
struct PeekOpened: Equatable {
  let text: String
  let storedKey: Bool
  /// The whole envelope of a message that is not a text ([text] holds its notification words); it has the key of its picture. Nil for a text.
  var content: String? = nil
}

enum PeekCore {
  /// The stand-in body every locked row holds (lib/features/chat/domain/encrypted_message_repository.dart lockedBodyPlaceholder).
  static let lockedPlaceholder = "🔒 Encrypted message"

  /// The real text of a locked push, or nil (then the notification keeps today's locked text). Rules in this order:
  /// 1. data.ownerId must equal push.userId, else nil.
  /// 2. A stored body that is not the placeholder is returned as is (no Olm; for a row that is not a text its notification words) only when data.storedSenderId == data.peerUserId (non-nil); otherwise rules 3-5 apply.
  /// 3. data.peerUserId must be non-nil, else nil; for olmType 0 it falls back to push.senderId. A push senderId that differs from a known peer => nil.
  /// 4. olmType 1: try each session whose peerUserId == the peer, in order; the first non-nil decrypt wins; none => nil.
  /// 5. olmType 0: id = decryptor.prekeySessionId(ct) (nil => nil). If a session has sessionId == id: it must have peerUserId == the peer (else nil); return decryptor.decrypt for it. Otherwise data.account must be non-nil and the result is decryptor.decryptInbound with the newest session's identity key; with no session, push.senderKey is used only if it and senderId are well-formed, senderId == peer and data.keyElsewhere is false.
  static func opened(push: PeekPush, data: PeekData, pickleKey: [UInt8], decryptor: PeekDecryptor) -> PeekOpened? {
    guard data.ownerId == push.userId else { return nil }
    // A stored text is the peer's preview only when the peer sent it; else go on to decrypt.
    if let body = data.storedBody, body != lockedPlaceholder, let known = data.peerUserId, data.storedSenderId == known {
      guard let content = data.storedContent else { return PeekOpened(text: body, storedKey: false) }
      return decryptor.words(content: content, messageId: push.messageId).map { PeekOpened(text: $0, storedKey: false, content: content) }
    }
    guard let peer = data.peerUserId ?? (push.olmType == 0 ? push.senderId : nil) else { return nil }
    if let si = push.senderId, let known = data.peerUserId, si != known { return nil }

    if push.olmType == 1 {
      for session in data.sessions where session.peerUserId == peer {
        if let text = decryptor.decrypt(sessionPickle: session.pickle, pickleKey: pickleKey, messageId: push.messageId, ct: push.ct, olmType: 1) {
          return PeekOpened(text: text, storedKey: true, content: decryptor.content)
        }
      }
      return nil
    }

    guard let id = decryptor.prekeySessionId(ct: push.ct) else { return nil }
    if let session = data.sessions.first(where: { $0.sessionId == id }) {
      guard session.peerUserId == peer else { return nil }
      guard let text = decryptor.decrypt(sessionPickle: session.pickle, pickleKey: pickleKey, messageId: push.messageId, ct: push.ct, olmType: 0) else { return nil }
      return PeekOpened(text: text, storedKey: true, content: decryptor.content)
    }
    guard let account = data.account else { return nil }
    let identityKey: String
    if let newest = data.sessions.first {
      guard newest.peerUserId == peer else { return nil }
      identityKey = newest.identityKey  // a stored session of this peer wins; sk is ignored
    } else if let sk = push.senderKey, let si = push.senderId, isSenderKey(sk), isUuid(si), si == peer, !data.keyElsewhere {
      identityKey = sk
    } else {
      return nil
    }
    let storedKey = true  // the push's own sk passed the shape, peer and key checks above; the app re-opens the message itself and replaces the saved text
    guard let text = decryptor.decryptInbound(accountPickle: account, pickleKey: pickleKey, identityKey: identityKey, messageId: push.messageId, ct: push.ct) else { return nil }
    return PeekOpened(text: text, storedKey: storedKey, content: decryptor.content)
  }

  /// What the extension may save into push_inbox, or nil. Only a text that was opened (opened.storedKey, which also covers the first-contact sk path) for a chat partner the store knows (data.peerUserId non-nil) is saved; the sender is that store peer, never the push's senderId.
  static func saveRow(push: PeekPush, data: PeekData, opened: PeekOpened?) -> (peerUserId: String, body: String, sealed: String)? {
    guard let opened = opened, opened.storedKey, let peer = data.peerUserId else { return nil }
    return (peer, opened.text, sealedHash(push.ct))
  }

  /// The same hash the app's opener keeps in `sealed`: SHA-256 of the ciphertext string's UTF-8 bytes, lowercase hex.
  static func sealedHash(_ ct: String) -> String {
    SHA256.hash(data: Data(ct.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  static func text(push: PeekPush, data: PeekData, pickleKey: [UInt8], decryptor: PeekDecryptor) -> String? {
    opened(push: push, data: data, pickleKey: pickleKey, decryptor: decryptor)?.text
  }

  private static func isSenderKey(_ s: String) -> Bool {
    guard s.utf8.count == 43 else { return false }
    for byte in s.utf8 {
      if (byte < 65 || byte > 90) && (byte < 97 || byte > 122) && (byte < 48 || byte > 57) && byte != 43 && byte != 47 {
        return false
      }
    }
    return true
  }

  /// True only for a non-empty emoji. The one rule for both the real reaction text and the "Sender: " prefix.
  static func reactionNamesSender(emoji: String?) -> Bool { emoji?.isEmpty == false }

  /// The notification text of a reaction push, built on the phone (EN/TR, same words as Android's reaction_* strings). Generic text when there is no emoji.
  static func reactionText(emoji: String?, quote: String?, quoteKind: String?, turkish: Bool) -> String {
    guard reactionNamesSender(emoji: emoji), let e = emoji else { return turkish ? "Mesajınıza yeni tepki" : "New reaction to your message" }
    if let q = quote, !q.isEmpty { return turkish ? "\"\(q)\" mesajınıza \(e) tepkisini verdi" : "Reacted \(e) to: \"\(q)\"" }
    switch quoteKind {
    case "photo": return turkish ? "Fotoğrafınıza \(e) tepkisini verdi" : "Reacted \(e) to your photo"
    case "video": return turkish ? "Videonuza \(e) tepkisini verdi" : "Reacted \(e) to your video"
    case "sticker": return turkish ? "Çıkartmanıza \(e) tepkisini verdi" : "Reacted \(e) to your sticker"
    case "voice": return turkish ? "Sesli mesajınıza \(e) tepkisini verdi" : "Reacted \(e) to your voice message"
    case "file": return turkish ? "Dosyanıza \(e) tepkisini verdi" : "Reacted \(e) to your file"
    default: return turkish ? "Mesajınıza \(e) tepkisini verdi" : "Reacted \(e) to your message"
    }
  }

  /// The body of a plain (not encrypted) reaction push: reactionText from e/q/qk, prefixed "Sender: " (first 1000 chars) when the push carries a non-empty "sender" (group push; a 1:1 has none).
  static func plainReactionBody(userInfo: [AnyHashable: Any], turkish: Bool) -> String {
    let text = reactionText(emoji: userInfo["e"] as? String, quote: userInfo["q"] as? String, quoteKind: userInfo["qk"] as? String, turkish: turkish)
    guard let sender = userInfo["sender"] as? String, !sender.isEmpty else { return text }
    return String("\(sender): \(text)".prefix(1000))
  }

  static func isUuid(_ s: String) -> Bool {
    return s.range(of: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .regularExpression) != nil
  }

  /// The emoji and the quote of a reaction push, or nil. Reads and decrypts only; saves nothing. Rules in this order:
  /// 1. data.ownerId == push.push.userId, else nil.
  /// 2. data.peerUserId (the phone's own copy) must be non-nil and equal push.reactorId, else nil.
  /// 3. Only sessions with peerUserId == the peer: olmType 1 tries each, first non-nil wins; olmType 0 uses only the stored session whose sessionId == decryptor.prekeySessionId(ct) (no inbound session ever).
  /// 4. quote = data.storedBody only when not data.storedSpecial, data.storedSenderId == data.ownerId, it is not lockedPlaceholder and not blank; cut to 60 characters plus "…".
  static func reaction(push: PeekReactionPush, data: PeekData, pickleKey: [UInt8], decryptor: PeekDecryptor) -> (emoji: String, quote: String?)? {
    let p = push.push
    guard data.ownerId == p.userId, let peer = data.peerUserId, peer == push.reactorId else { return nil }
    var emoji: String?
    if p.olmType == 1 {
      for session in data.sessions where session.peerUserId == peer {
        if let e = decryptor.decryptReaction(sessionPickle: session.pickle, pickleKey: pickleKey, messageId: p.messageId, reactorId: peer, ct: p.ct, olmType: 1) { emoji = e; break }
      }
    } else if let id = decryptor.prekeySessionId(ct: p.ct), let session = data.sessions.first(where: { $0.sessionId == id && $0.peerUserId == peer }) {
      emoji = decryptor.decryptReaction(sessionPickle: session.pickle, pickleKey: pickleKey, messageId: p.messageId, reactorId: peer, ct: p.ct, olmType: 0)
    }
    guard let shown = emoji, !shown.isEmpty else { return nil }
    var quote: String? = nil
    if !data.storedSpecial, let body = data.storedBody, data.storedSenderId == data.ownerId, body != lockedPlaceholder, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      quote = body.count > 60 ? String(body.prefix(60)) + "…" : body
    }
    return (shown, quote)
  }

  /// What a PLAIN push (not encrypted, not a reaction) may save into push_inbox, or nil. Saved only when the push carries sender_id (the server sets it only when the body is the real text) in uuid shape, with uuid message_id and conversation_id and user_id, and a body that is not empty and not the locked placeholder. Saves nothing itself.
  static func plainSave(userInfo: [AnyHashable: Any]) -> (userId: String, conversationId: String, messageId: String, senderId: String, body: String)? {
    guard (userInfo["encrypted"] as? String) != "true", (userInfo["kind"] as? String) != "reaction",
          let senderId = userInfo["sender_id"] as? String, isUuid(senderId),
          let messageId = userInfo["message_id"] as? String, isUuid(messageId),
          let conversationId = userInfo["conversation_id"] as? String, isUuid(conversationId),
          let userId = userInfo["user_id"] as? String, isUuid(userId),
          let body = userInfo["body"] as? String, !body.isEmpty, body != lockedPlaceholder
    else { return nil }
    return (userId, conversationId, messageId, senderId, body)
  }
}
