import Foundation
import Security
import XCTest

@testable import Runner

// Runs ONLY on macOS (GitHub CI job `ios`, step "Native iOS tests (simulator)").
//
// KeychainMigration.migrate (Runner) and PeekCore.text / PeekPush (the
// notification extension's pure core; PushPeekCore.swift is also compiled into
// this test target, since an app extension cannot be imported) are driven
// through their injected seams: a stand-in keychain and a stand-in decryptor,
// both written from the contract, never from the implementation.

// MARK: - A keychain stand-in

/// Items per (access group, account), as the real keychain keeps them. Every
/// call is logged in order; failures can be injected per call kind.
final class FakeKeychain: KeychainItems {
  var items: [String: String] = [:]
  var log: [String] = []
  /// read(account, group) answers this error instead of the item.
  var readErrors: [String: OSStatus] = [:]
  /// add(account, group) fails with this status (nothing stored).
  var addErrors: [String: OSStatus] = [:]
  /// delete(account, group) fails with this status (nothing removed).
  var deleteErrors: [String: OSStatus] = [:]
  /// add(account, group) stores this value instead of the one given: the read-back differs.
  var corruptAdds: [String: String] = [:]

  static func k(_ account: String, _ group: String) -> String { "\(group)|\(account)" }

  func read(account: String, group: String) -> KeychainRead {
    let key = FakeKeychain.k(account, group)
    log.append("read \(key)")
    if let e = readErrors[key] { return .error(e) }
    if let v = items[key] { return .value(v) }
    return .missing
  }

  func add(account: String, value: String, group: String) -> OSStatus {
    let key = FakeKeychain.k(account, group)
    log.append("add \(key)")
    if let e = addErrors[key] { return e }
    if items[key] != nil { return errSecDuplicateItem }
    items[key] = corruptAdds[key] ?? value
    return errSecSuccess
  }

  func delete(account: String, group: String) -> OSStatus {
    let key = FakeKeychain.k(account, group)
    log.append("delete \(key)")
    if let e = deleteErrors[key] { return e }
    return items.removeValue(forKey: key) == nil ? errSecItemNotFound : errSecSuccess
  }
}

final class KeychainMigrationTests: XCTestCase {
  let legacy = "TEAM123.com.esd.sis"
  let group = "TEAM123.com.esd.sis.crypto"
  let store = "sis.store.key"
  let pickle = "sis.olm.pickle.key"
  let v1 = String(repeating: "a1", count: 32)
  let v2 = String(repeating: "0f", count: 32)

  func run(_ kc: FakeKeychain) -> [String: KeychainMigration.Outcome] {
    KeychainMigration.migrate(items: kc, legacyGroup: legacy, newGroup: group)
  }

  func testNothingInTheOldGroupMovesNothing() {
    let kc = FakeKeychain()
    XCTAssertEqual(run(kc), [store: .nothingToMove, pickle: .nothingToMove])
    XCTAssertFalse(kc.log.contains { $0.hasPrefix("add") || $0.hasPrefix("delete") }, "\(kc.log)")
  }

  func testBothKeysMoveAndTheOldCopyIsDeletedOnlyAfterTheReadBack() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.items[FakeKeychain.k(pickle, legacy)] = v2

    XCTAssertEqual(run(kc), [store: .moved, pickle: .moved])

    XCTAssertEqual(kc.items, [FakeKeychain.k(store, group): v1, FakeKeychain.k(pickle, group): v2])
    for account in [store, pickle] {
      let add = kc.log.firstIndex(of: "add \(FakeKeychain.k(account, group))")
      let del = kc.log.firstIndex(of: "delete \(FakeKeychain.k(account, legacy))")
      XCTAssertNotNil(add, "\(account): \(kc.log)")
      XCTAssertNotNil(del, "\(account): \(kc.log)")
      guard let a = add, let d = del else { continue }
      guard a < d else {
        XCTFail("\(account): the old copy was deleted before the add: \(kc.log)")
        continue
      }
      let readBack = kc.log[(a + 1)..<d].contains("read \(FakeKeychain.k(account, group))")
      XCTAssertTrue(readBack, "\(account): no read-back between add and delete: \(kc.log)")
    }
  }

  func testEveryCallNamesItsGroupAndTheNewGroupIsNeverDeleted() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    _ = run(kc)
    for line in kc.log {
      XCTAssertTrue(line.contains("|"), line)
      if line.hasPrefix("add") { XCTAssertTrue(line.hasPrefix("add \(group)|"), line) }
      if line.hasPrefix("delete") { XCTAssertTrue(line.hasPrefix("delete \(legacy)|"), line) }
    }
  }

  func testInterruptedAfterTheAddFinishesOnTheNextStart() {
    // The app stopped after the add, before the delete: both groups hold the same value.
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.items[FakeKeychain.k(store, group)] = v1

    XCTAssertEqual(run(kc)[store], .alreadyThere)
    XCTAssertEqual(kc.items, [FakeKeychain.k(store, group): v1])
    XCTAssertFalse(kc.log.contains("add \(FakeKeychain.k(store, group))"), "\(kc.log)")
  }

  func testADifferentValueInTheNewGroupIsAConflictAndNothingIsDeleted() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.items[FakeKeychain.k(store, group)] = v2

    XCTAssertEqual(run(kc)[store], .conflict)
    XCTAssertEqual(kc.items[FakeKeychain.k(store, legacy)], v1)
    XCTAssertEqual(kc.items[FakeKeychain.k(store, group)], v2)
    XCTAssertFalse(kc.log.contains { $0.hasPrefix("delete") || $0.hasPrefix("add") }, "\(kc.log)")
  }

  func testAReadBackThatDiffersFailsAndKeepsTheOldCopy() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.corruptAdds[FakeKeychain.k(store, group)] = v2

    XCTAssertEqual(run(kc)[store], .failed)
    XCTAssertEqual(kc.items[FakeKeychain.k(store, legacy)], v1)
    XCTAssertFalse(kc.log.contains("delete \(FakeKeychain.k(store, legacy))"), "\(kc.log)")
  }

  func testAFailedAddFailsAndKeepsTheOldCopy() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.addErrors[FakeKeychain.k(store, group)] = errSecMissingEntitlement

    XCTAssertEqual(run(kc)[store], .failed)
    XCTAssertEqual(kc.items, [FakeKeychain.k(store, legacy): v1])
  }

  func testAFailedDeleteFailsAndTheNextStartFinishes() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.deleteErrors[FakeKeychain.k(store, legacy)] = errSecInteractionNotAllowed

    XCTAssertEqual(run(kc)[store], .failed)
    XCTAssertEqual(kc.items[FakeKeychain.k(store, group)], v1)
    XCTAssertEqual(kc.items[FakeKeychain.k(store, legacy)], v1)

    kc.deleteErrors = [:]
    XCTAssertEqual(run(kc)[store], .alreadyThere)
    XCTAssertEqual(kc.items, [FakeKeychain.k(store, group): v1])
  }

  func testAReadErrorFailsAndChangesNothing() {
    for errorGroup in [legacy, group] {
      let kc = FakeKeychain()
      kc.items[FakeKeychain.k(store, legacy)] = v1
      kc.readErrors[FakeKeychain.k(store, errorGroup)] = errSecInteractionNotAllowed

      XCTAssertEqual(run(kc)[store], .failed, errorGroup)
      XCTAssertEqual(kc.items, [FakeKeychain.k(store, legacy): v1], errorGroup)
    }
  }

  func testAFailedAccountDoesNotStopTheNextOne() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.items[FakeKeychain.k(pickle, legacy)] = v2
    kc.addErrors[FakeKeychain.k(store, group)] = errSecMissingEntitlement

    XCTAssertEqual(run(kc), [store: .failed, pickle: .moved])
    XCTAssertEqual(kc.items[FakeKeychain.k(pickle, group)], v2)
  }

  func testASecondRunAfterAMoveHasNothingToMove() {
    let kc = FakeKeychain()
    kc.items[FakeKeychain.k(store, legacy)] = v1
    kc.items[FakeKeychain.k(pickle, legacy)] = v2
    _ = run(kc)
    let after = kc.items
    XCTAssertEqual(run(kc), [store: .nothingToMove, pickle: .nothingToMove])
    XCTAssertEqual(kc.items, after)
  }
}

// MARK: - A decryptor stand-in

final class FakeDecryptor: PeekDecryptor {
  var log: [String] = []
  var prekeyIds: [String: String] = [:]
  /// session pickle -> text it decrypts to (others: nil)
  var sessionTexts: [String: String] = [:]
  /// account pickle + identity key -> text
  var inboundTexts: [String: String] = [:]
  var seenKeys: [[UInt8]] = []
  /// The chat each message was opened for.
  var chats: [String] = []

  func prekeySessionId(ct: String) -> String? {
    log.append("prekey \(ct)")
    return prekeyIds[ct]
  }

  func decrypt(sessionPickle: String, pickleKey: [UInt8], conversationId: String, messageId: String, ct: String, olmType: Int32) -> String? {
    log.append("decrypt \(sessionPickle) \(messageId) \(olmType)")
    seenKeys.append(pickleKey)
    chats.append(conversationId)
    return sessionTexts[sessionPickle]
  }

  func decryptInbound(accountPickle: String, pickleKey: [UInt8], identityKey: String, conversationId: String, messageId: String, ct: String) -> String? {
    log.append("inbound \(accountPickle) \(identityKey) \(messageId)")
    seenKeys.append(pickleKey)
    chats.append(conversationId)
    return inboundTexts["\(accountPickle)+\(identityKey)"]
  }

  /// session pickle -> emoji a reaction decrypts to (others: nil)
  var reactionTexts: [String: String] = [:]

  func decryptReaction(sessionPickle: String, pickleKey: [UInt8], messageId: String, reactorId: String, ct: String, olmType: Int32) -> String? {
    log.append("reaction \(sessionPickle) \(messageId) \(reactorId) \(olmType)")
    seenKeys.append(pickleKey)
    return reactionTexts[sessionPickle]
  }

  /// stored group session -> text its messages decrypt to (others: nil)
  var groupTexts: [String: String] = [:]
  /// pickle, plus "+identity key" for an account -> the stored form of the group key it opens (others: nil)
  var groupKeys: [String: String] = [:]

  func decryptGroup(stored: String, pickleKey: [UInt8], conversationId: String, senderId: String, messageId: String, reactorId: String?, ct: String) -> String? {
    log.append("group \(stored) \(conversationId) \(senderId) \(messageId) \(reactorId ?? "-")")
    return groupTexts[stored]
  }

  func groupKey(pickle: String, identityKey: String?, pickleKey: [UInt8], conversationId: String, senderId: String, ct: String, keyCt: String, olmType: Int32) -> String? {
    log.append("groupKey \(pickle) \(identityKey ?? "-") \(senderId) \(keyCt) \(olmType)")
    return groupKeys[identityKey.map { "\(pickle)+\($0)" } ?? pickle]
  }

  /// The envelope the next decrypt opened (a message that is not a text).
  var content: String?

  func words(content: String, messageId: String) -> String? { "words of \(content) for \(messageId)" }
}

final class PeekCoreTests: XCTestCase {
  let key: [UInt8] = Array(repeating: 7, count: 32)

  func push(ot: String = "1", ct: String = "CT") -> PeekPush {
    PeekPush(userInfo: [
      "encrypted": "true", "message_id": "m1", "conversation_id": "c1", "user_id": "me",
      "ct": ct, "ot": ot,
    ])!
  }

  func row(_ id: String, peer: String = "peer", ik: String? = nil) -> PeekSessionRow {
    PeekSessionRow(sessionId: id, peerUserId: peer, identityKey: ik ?? "IK-\(id)", pickle: "P-\(id)")
  }

  func data(
    owner: String? = "me", peer: String? = "peer", body: String? = PeekCore.lockedPlaceholder,
    account: String? = "ACC", sessions: [PeekSessionRow] = [], sender: String? = nil
  ) -> PeekData {
    PeekData(ownerId: owner, peerUserId: peer, storedBody: body, account: account, sessions: sessions, storedSenderId: sender)
  }

  func text(_ p: PeekPush, _ d: PeekData, _ dec: FakeDecryptor) -> String? {
    PeekCore.text(push: p, data: d, pickleKey: key, decryptor: dec)
  }

  // MARK: a message that is not a text

  func testAnOpenedPhotoComesWithItsEnvelope() {
    let dec = FakeDecryptor()
    dec.sessionTexts = ["P-s1": "Photo"]
    dec.content = "ENVELOPE"
    let opened = PeekCore.opened(push: push(), data: data(sessions: [row("s1")]), pickleKey: key, decryptor: dec)
    XCTAssertEqual(opened, PeekOpened(text: "Photo", storedKey: true, content: "ENVELOPE"))
  }

  func testAStoredPhotoIsWordedFromItsRowWithoutOlm() {
    let dec = FakeDecryptor()
    var d = data(body: "", sessions: [row("s1")], sender: "peer")
    d.storedContent = "ROW"
    let opened = PeekCore.opened(push: push(), data: d, pickleKey: key, decryptor: dec)
    XCTAssertEqual(opened, PeekOpened(text: "words of ROW for m1", storedKey: false, content: "ROW"))
    XCTAssertEqual(dec.log, [])
  }

  // MARK: PeekPush(userInfo:)

  func testAPushWithAllKeysIsRead() {
    let p = push(ot: "0")
    XCTAssertEqual(p.messageId, "m1")
    XCTAssertEqual(p.conversationId, "c1")
    XCTAssertEqual(p.userId, "me")
    XCTAssertEqual(p.ct, "CT")
    XCTAssertEqual(p.olmType, 0)
    XCTAssertEqual(push(ot: "1").olmType, 1)
  }

  func testAPushThatIsNotEncryptedOrLacksAKeyIsNil() {
    let full: [AnyHashable: Any] = [
      "encrypted": "true", "message_id": "m1", "conversation_id": "c1", "user_id": "me",
      "ct": "CT", "ot": "1",
    ]
    XCTAssertNotNil(PeekPush(userInfo: full))
    for k in ["message_id", "conversation_id", "user_id", "ct", "ot", "encrypted"] {
      var missing = full
      missing.removeValue(forKey: k)
      XCTAssertNil(PeekPush(userInfo: missing), "without \(k)")
      if k != "encrypted" {
        var empty = full
        empty[k] = ""
        XCTAssertNil(PeekPush(userInfo: empty), "empty \(k)")
      }
    }
    for bad in ["false", "1", "TRUE"] {
      var p = full
      p["encrypted"] = bad
      XCTAssertNil(PeekPush(userInfo: p), "encrypted=\(bad)")
    }
    for ot in ["3", "-1", "01"] {
      var p = full
      p["ot"] = ot
      XCTAssertNil(PeekPush(userInfo: p), "ot=\(ot)")
    }
    var number = full
    number["ot"] = 1
    XCTAssertNil(PeekPush(userInfo: number), "ot as a number: FCM data values are strings")
  }

  // MARK: PeekCore.text rules

  func testAnotherOwnersStoreGivesNilWithoutOlm() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s1"] = "hi"
    XCTAssertNil(text(push(), data(owner: "someone-else", sessions: [row("s1")]), dec))
    XCTAssertNil(text(push(), data(owner: nil, body: "stored", sessions: [row("s1")]), dec))
    XCTAssertTrue(dec.log.isEmpty, "\(dec.log)")
  }

  // t_5d6bdca09e: only a stored text the chat's known peer sent is shown as is.
  func testAStoredRealBodyIsShownWithoutOlm() {
    let dec = FakeDecryptor()
    XCTAssertEqual(text(push(), data(body: "already open", sender: "peer"), dec), "already open")
    XCTAssertTrue(dec.log.isEmpty, "\(dec.log)")
  }

  func testAStoredBodyNotSentByTheKnownPeerGoesToOlm() {
    let cases: [(String, String?, String?)] = [
      ("sent by me", "peer", "me"),
      ("sent by a third id", "peer", "intruder"),
      ("sender unknown", "peer", nil),
    ]
    for (desc, peer, sender) in cases {
      let dec = FakeDecryptor()
      dec.sessionTexts["P-s1"] = "real"
      XCTAssertEqual(text(push(), data(peer: peer, body: "forged", sessions: [row("s1")], sender: sender), dec), "real", desc)
      // Olm cannot open it: locked, never the stored text.
      let none = FakeDecryptor()
      XCTAssertNil(text(push(), data(peer: peer, body: "forged", sessions: [row("s1")], sender: sender), none), desc)
    }
  }

  func testAStoredBodyWithNoKnownPeerIsNotShown() {
    for sender in ["peer", nil] as [String?] {
      let dec = FakeDecryptor()
      XCTAssertNil(text(push(), data(peer: nil, body: "forged", sender: sender), dec), "sender \(sender ?? "nil")")
    }
  }

  func testThePlaceholderOrNoStoredRowGoesToOlm() {
    for body in [PeekCore.lockedPlaceholder, nil] as [String?] {
      let dec = FakeDecryptor()
      dec.sessionTexts["P-s1"] = "real"
      XCTAssertEqual(text(push(), data(body: body, sessions: [row("s1")]), dec), "real")
    }
  }

  func testNoPeerGivesNil() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s1"] = "real"
    XCTAssertNil(text(push(), data(peer: nil, sessions: [row("s1")]), dec))
  }

  func testNormalMessageTriesThePeersSessionsInOrderAndTheFirstTextWins() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s2"] = "second"
    dec.sessionTexts["P-s3"] = "third"
    dec.sessionTexts["P-x"] = "other peer"
    let sessions = [row("x", peer: "intruder"), row("s1"), row("s2"), row("s3")]

    XCTAssertEqual(text(push(ot: "1"), data(sessions: sessions), dec), "second")
    XCTAssertEqual(dec.log, ["decrypt P-s1 m1 1", "decrypt P-s2 m1 1"])
    XCTAssertEqual(dec.seenKeys, [key, key], "the pickle key is passed through")
  }

  func testNormalMessageWithNoSessionThatOpensItGivesNil() {
    let dec = FakeDecryptor()
    XCTAssertNil(text(push(ot: "1"), data(sessions: [row("s1"), row("s2")]), dec))
    XCTAssertNil(text(push(ot: "1"), data(sessions: []), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("inbound") }, "\(dec.log)")
  }

  func testPreKeyMessageWithoutASessionIdGivesNil() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s1"] = "x"
    XCTAssertNil(text(push(ot: "0"), data(sessions: [row("s1")]), dec))
    XCTAssertEqual(dec.log, ["prekey CT"])
  }

  func testPreKeyMessageForAStoredSessionUsesThatSession() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "s2"
    dec.sessionTexts["P-s2"] = "from s2"
    dec.inboundTexts["ACC+IK-s1"] = "inbound must not be used"

    XCTAssertEqual(text(push(ot: "0"), data(sessions: [row("s1"), row("s2")]), dec), "from s2")
    XCTAssertEqual(dec.log, ["prekey CT", "decrypt P-s2 m1 0"])
  }

  func testPreKeyMessageForAnotherPeersSessionGivesNil() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "s9"
    dec.sessionTexts["P-s9"] = "stolen"
    dec.inboundTexts["ACC+IK-s1"] = "inbound"

    XCTAssertNil(text(push(ot: "0"), data(sessions: [row("s1"), row("s9", peer: "intruder")]), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("decrypt") || $0.hasPrefix("inbound") }, "\(dec.log)")
  }

  func testPreKeyMessageForANewSessionOpensInboundWithTheNewestIdentityKey() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-newest"] = "fresh"
    let sessions = [row("a", ik: "IK-newest"), row("b", ik: "IK-older")]

    XCTAssertEqual(text(push(ot: "0"), data(sessions: sessions), dec), "fresh")
    XCTAssertEqual(dec.log, ["prekey CT", "inbound ACC IK-newest m1"])
    XCTAssertEqual(dec.seenKeys, [key])
  }

  // t_5d6bdca09e: the newest stored session lends its identity key only when it is the peer's.
  func testPreKeyMessageForANewSessionWhoseNewestSessionIsAnotherUsersGivesNil() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-a"] = "opened with another user's key"
    let sessions = [row("a", peer: "intruder"), row("b")]
    XCTAssertNil(text(push(ot: "0"), data(sessions: sessions), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("inbound") }, "\(dec.log)")
  }

  func testPreKeyMessageForANewSessionNeedsSessionsAndAnAccount() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-a"] = "fresh"
    XCTAssertNil(text(push(ot: "0"), data(sessions: []), dec))
    XCTAssertNil(text(push(ot: "0"), data(account: nil, sessions: [row("a")]), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("inbound") }, "\(dec.log)")
  }
}

// MARK: - The first-message unlock (push sk/si)

// The iPhone first-message unlock (push sk/si) in PeekCore.text and
// PeekPush(userInfo:), driven through FakeDecryptor (KeychainPeekTests.swift).
// Written from the contract (t_af9e46f598, security P1-P6), never from the code.

final class PeekSenderKeyTests: XCTestCase {
  // MARK: - Helpers
  let key: [UInt8] = Array(repeating: 7, count: 32)
  let peer = "6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f"
  let other = "0a9b8c7d-6e5f-4a3b-8c2d-1e0f9a8b7c6d"
  let validSk = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789+/AbCdE"
  let otherSk = "ZyXwVuTsRqPoNmLkJiHgFeDcBa9876543210/+ZyXwV"

  func push(ot: String = "0", sk: String? = nil, si: String? = nil) -> PeekPush {
    var userInfo: [AnyHashable: Any] = [
      "encrypted": "true",
      "message_id": "m1",
      "conversation_id": "c1",
      "user_id": "me",
      "ct": "CT",
      "ot": ot
    ]
    if let sk = sk { userInfo["sk"] = sk }
    if let si = si { userInfo["si"] = si }
    return PeekPush(userInfo: userInfo)!
  }

  func data(peer: String? = nil, account: String? = "ACC", sessions: [PeekSessionRow] = [], keyElsewhere: Bool = false) -> PeekData {
    PeekData(ownerId: "me", peerUserId: peer, storedBody: PeekCore.lockedPlaceholder, account: account, sessions: sessions, keyElsewhere: keyElsewhere)
  }

  func text(_ p: PeekPush, _ d: PeekData, _ dec: FakeDecryptor) -> String? {
    PeekCore.text(push: p, data: d, pickleKey: key, decryptor: dec)
  }

  // MARK: - Tests

  func testPeekPushKeepsSkAndSi() {
    // Valid sk and si
    let pushValid = push(sk: validSk, si: peer)
    XCTAssertEqual(pushValid.senderKey, validSk)
    XCTAssertEqual(pushValid.senderId, peer)

    // Malformed sk and si
    let pushMalformed = push(sk: "short", si: "bob")
    XCTAssertEqual(pushMalformed.senderKey, "short")
    XCTAssertEqual(pushMalformed.senderId, "bob")

    // Empty strings
    let pushEmpty = push(sk: "", si: "")
    XCTAssertNil(pushEmpty.senderKey)
    XCTAssertNil(pushEmpty.senderId)

    // Nil values
    let pushNil = push(sk: nil, si: nil)
    XCTAssertNil(pushNil.senderKey)
    XCTAssertNil(pushNil.senderId)

    // Sk present, si nil
    let pushSkOnly = push(sk: "short", si: nil)
    XCTAssertEqual(pushSkOnly.senderKey, "short")
    XCTAssertNil(pushSkOnly.senderId)

    // Sk nil, si present
    let pushSiOnly = push(sk: nil, si: "bob")
    XCTAssertNil(pushSiOnly.senderKey)
    XCTAssertEqual(pushSiOnly.senderId, "bob")
  }

  func testOt0NoSessionsValidSk() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    let p = push(ot: "0", sk: validSk, si: peer)
    let d = data(peer: peer)
    let result = text(p, d, dec)

    XCTAssertEqual(result, "inbound text")
    XCTAssertEqual(dec.log, ["prekey CT", "inbound ACC \(validSk) m1"])
  }

  func testOt0PeerUserIdNil() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    let p = push(ot: "0", sk: validSk, si: peer)
    let d = data(peer: nil)
    let result = text(p, d, dec)

    XCTAssertEqual(result, "inbound text")
    XCTAssertEqual(dec.log, ["prekey CT", "inbound ACC \(validSk) m1"])
  }

  func testOt0GroupOpensNoOlmMessage() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"
    var d = data(peer: nil)
    d.isGroup = true
    XCTAssertNil(text(push(ot: "0", sk: validSk, si: peer), d, dec))
    XCTAssertEqual(dec.log, [])
  }

  func testOlmMessageIsOpenedForThePushedChat() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    _ = text(push(ot: "0", sk: validSk, si: peer), data(peer: peer), dec)
    let session = PeekSessionRow(sessionId: "s1", peerUserId: peer, identityKey: "IK-s1", pickle: "P-s1")
    _ = text(push(ot: "1", si: peer), data(peer: peer, sessions: [session]), dec)
    XCTAssertEqual(dec.chats, ["c1", "c1"])
  }

  func testOt0StoredSessionOverridesSk() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-stored"] = "stored inbound"

    let session = PeekSessionRow(sessionId: "a", peerUserId: peer, identityKey: "IK-stored", pickle: "P-a")
    let p = push(ot: "0", sk: otherSk, si: peer)
    let d = data(peer: peer, sessions: [session])
    let result = text(p, d, dec)

    XCTAssertEqual(result, "stored inbound")
    XCTAssertTrue(dec.log.contains("prekey CT"))
    XCTAssertTrue(dec.log.contains("inbound ACC IK-stored m1"))
    XCTAssertFalse(dec.log.contains(where: { $0.contains(otherSk) }), "\(dec.log)")
  }

  func testOt0SiNotPeerNilInbound() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    let p = push(ot: "0", sk: validSk, si: other)
    let d = data(peer: peer)
    let result = text(p, d, dec)

    XCTAssertNil(result)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") || $0.contains("decrypt") }))

    // ot 1 with session decrypt
    let session = PeekSessionRow(sessionId: "s1", peerUserId: peer, identityKey: "IK-s1", pickle: "P-s1")
    dec.sessionTexts["P-s1"] = "hi"
    let p1 = push(ot: "1", sk: validSk, si: other)
    let d1 = data(peer: peer, sessions: [session])
    let result1 = text(p1, d1, dec)

    XCTAssertNil(result1)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") || $0.contains("decrypt") }))
  }

  func testBadShape() {
    let sk42 = String(repeating: "a", count: 42)
    let sk44 = String(repeating: "a", count: 44)
    let sk43Dash = String(repeating: "a", count: 42) + "-"
    let sk43Equals = String(repeating: "a", count: 42) + "="
    let sk43Space = String(repeating: "a", count: 42) + " "
    let badSkCases = [
      ("42 chars", sk42),
      ("44 chars", sk44),
      ("43 chars with dash", sk43Dash),
      ("43 chars with equals", sk43Equals),
      ("43 chars with space", sk43Space),
      ("43 chars with a non-ASCII letter", String(repeating: "a", count: 42) + "é")
    ]

    let badSiCases = [
      ("not-a-uuid", "not-a-uuid"),
      ("missing one char", String(peer.dropLast())),
      ("one hex digit too many at the end", peer + "0"),
      ("one hex digit too many at the start", "0" + peer),
      ("hex digit replaced with g", peer.replacingOccurrences(of: "a", with: "g")),
      // t_5d6bdca09e: only the lowercase form a uuid column prints.
      ("uppercase", peer.uppercased())
    ]

    // Each bad value is the ONLY thing wrong: si equals the peer (or the
    // chat has none) and the fake would decrypt with whatever key it gets.
    for (desc, badSk) in badSkCases {
      let dec = FakeDecryptor()
      dec.prekeyIds["CT"] = "new"
      dec.inboundTexts["ACC+\(badSk)"] = "opened with a bad key"
      XCTAssertNil(text(push(ot: "0", sk: badSk, si: peer), data(peer: peer), dec), "Bad sk case: \(desc)")
      XCTAssertFalse(dec.log.contains(where: { $0.hasPrefix("inbound") }), "Bad sk case: \(desc): \(dec.log)")
    }

    for (desc, badSi) in badSiCases {
      for known in [nil, badSi] as [String?] {
        let dec = FakeDecryptor()
        dec.prekeyIds["CT"] = "new"
        dec.inboundTexts["ACC+\(validSk)"] = "opened for a bad sender id"
        XCTAssertNil(text(push(ot: "0", sk: validSk, si: badSi), data(peer: known), dec), "Bad si case: \(desc), known peer \(known ?? "none")")
        XCTAssertFalse(dec.log.contains(where: { $0.hasPrefix("inbound") }), "Bad si case: \(desc): \(dec.log)")
      }
    }
  }

  func testKeyElsewhereTrue() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    let p = push(ot: "0", sk: validSk, si: peer)
    let d = data(peer: peer, keyElsewhere: true)
    let result = text(p, d, dec)

    XCTAssertNil(result)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") }))
  }

  func testAccountNil() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    let p = push(ot: "0", sk: validSk, si: peer)
    let d = data(peer: peer, account: nil)
    let result = text(p, d, dec)

    XCTAssertNil(result)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") }))
  }

  func testMissingSkOrSi() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "inbound text"

    // Missing sk
    let p1 = push(ot: "0", sk: nil, si: peer)
    let d1 = data(peer: peer)
    let result1 = text(p1, d1, dec)
    XCTAssertNil(result1)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") }))

    // Missing si
    let p2 = push(ot: "0", sk: validSk, si: nil)
    let d2 = data(peer: peer)
    let result2 = text(p2, d2, dec)
    XCTAssertNil(result2)
    XCTAssertFalse(dec.log.contains(where: { $0.contains("inbound") }))
  }

  func testOt1IgnoresSkSi() {
    let session = PeekSessionRow(sessionId: "s1", peerUserId: peer, identityKey: "IK-s1", pickle: "P-s1")
    func fresh() -> FakeDecryptor {
      let dec = FakeDecryptor()
      dec.prekeyIds["CT"] = "new"
      dec.sessionTexts["P-s1"] = "hi"
      dec.inboundTexts["ACC+\(validSk)"] = "sk must not be used"
      return dec
    }

    // A stored session opens it; sk plays no part.
    let d1 = fresh()
    XCTAssertEqual(text(push(ot: "1", sk: validSk, si: peer), data(peer: peer, sessions: [session]), d1), "hi")
    XCTAssertEqual(d1.log, ["decrypt P-s1 m1 1"])

    // No session: nothing opens it, sk is not used for an inbound session.
    let d2 = fresh()
    XCTAssertNil(text(push(ot: "1", sk: validSk, si: peer), data(peer: peer, sessions: []), d2))
    XCTAssertFalse(d2.log.contains(where: { $0.hasPrefix("inbound") || $0.hasPrefix("prekey") }), "\(d2.log)")

    // No known chat peer: si does not become the peer for a normal message.
    let d3 = fresh()
    XCTAssertNil(text(push(ot: "1", sk: validSk, si: peer), data(peer: nil, sessions: [session]), d3))
    XCTAssertTrue(d3.log.isEmpty, "\(d3.log)")
  }

  func testDecryptFailure() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    // inboundTexts empty

    let p = push(ot: "0", sk: validSk, si: peer)
    let d = data(peer: peer)
    let result = text(p, d, dec)

    XCTAssertNil(result)
    XCTAssertEqual(dec.log, ["prekey CT", "inbound ACC \(validSk) m1"], "the decrypt was tried and failed")
  }

  func testOt0NoKnownPeerUsesTheSendersStoredSessionNotSk() {
    // The store reader returns the sender id's sessions when the chat has no known peer.
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-stored"] = "stored inbound"
    dec.inboundTexts["ACC+\(validSk)"] = "sk must not be used"
    let session = PeekSessionRow(sessionId: "a", peerUserId: peer, identityKey: "IK-stored", pickle: "P-a")

    XCTAssertEqual(text(push(ot: "0", sk: validSk, si: peer), data(peer: nil, sessions: [session]), dec), "stored inbound")
    XCTAssertEqual(dec.log, ["prekey CT", "inbound ACC IK-stored m1"])
  }

  func testOt0StoredSessionIdOfTheSenderDecryptsThatSession() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "a"
    dec.sessionTexts["P-a"] = "from a"
    dec.inboundTexts["ACC+\(validSk)"] = "sk must not be used"
    let session = PeekSessionRow(sessionId: "a", peerUserId: peer, identityKey: "IK-a", pickle: "P-a")

    XCTAssertEqual(text(push(ot: "0", sk: validSk, si: peer), data(peer: peer, sessions: [session]), dec), "from a")
    XCTAssertEqual(dec.log, ["prekey CT", "decrypt P-a m1 0"])
  }

  func testTheValidCaseAlsoPassesThePickleKey() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "x"
    _ = text(push(ot: "0", sk: validSk, si: peer), data(peer: peer), dec)
    XCTAssertEqual(dec.seenKeys, [key])
  }

  func testValidSkLength() {
    XCTAssertEqual(validSk.count, 43, "validSk should be 43 characters")
    XCTAssertEqual(otherSk.count, 43)
    XCTAssertNotEqual(otherSk, validSk)
  }
}

// MARK: - What may be saved (PeekCore.opened, slice 3)

// PeekCore.opened storedKey: a key already on the phone (stored session,
// stored session id, inbound with the stored peer key) or the push sk (first
// contact, after the shape/peer/key checks; rule B1 t_a7085eeee6) may lead to a
// save; a stored body never does. text() == opened()?.text.
// Written from the contract (t_176cbd956f), never from the code. Draft: test_writer.

final class PeekOpenedTests: XCTestCase {
  // MARK: - Helpers

  let key: [UInt8] = Array(repeating: 7, count: 32)
  let peer = "6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f"
  let validSk = "AbCdEfGhIjKlMnOpQrStUvWxYz0123456789+/AbCdE"

  func push(ot: String, sk: String? = nil, si: String? = nil) -> PeekPush {
    var u: [AnyHashable: Any] = ["encrypted": "true",
                                 "message_id": "m1",
                                 "conversation_id": "c1",
                                 "user_id": "me",
                                 "ct": "CT",
                                 "ot": ot]
    if let sk = sk { u["sk"] = sk }
    if let si = si { u["si"] = si }
    return PeekPush(userInfo: u)!
  }

  func row(_ id: String, peer p: String? = nil, ik: String? = nil) -> PeekSessionRow {
    PeekSessionRow(sessionId: id,
                   peerUserId: p ?? peer,
                   identityKey: ik ?? "IK-\(id)",
                   pickle: "P-\(id)")
  }

  func data(noPeer: Bool = false,
            body: String? = PeekCore.lockedPlaceholder,
            sender: String? = nil,
            sessions: [PeekSessionRow] = []) -> PeekData {
    let peerUserId: String? = noPeer ? nil : peer
    return PeekData(ownerId: "me",
                    peerUserId: peerUserId,
                    storedBody: body,
                    account: "ACC",
                    sessions: sessions,
                    storedSenderId: sender)
  }

  func opened(_ p: PeekPush, _ d: PeekData, _ dec: FakeDecryptor) -> PeekOpened? {
    PeekCore.opened(push: p, data: d, pickleKey: key, decryptor: dec)
  }

  // MARK: - Tests

  func testOt1StoredSessionIsStoredKey() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s1"] = "hi"
    let p = push(ot: "1")
    let d = data(sessions: [row("s1")])
    let result = opened(p, d, dec)
    XCTAssertEqual(result, PeekOpened(text: "hi", storedKey: true))
  }

  func testOt0StoredSessionIdIsStoredKey() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "s1"
    dec.sessionTexts["P-s1"] = "pre"
    let p = push(ot: "0")
    let d = data(sessions: [row("s1")])
    let result = opened(p, d, dec)
    XCTAssertEqual(result, PeekOpened(text: "pre", storedKey: true))
  }

  func testOt0InboundWithStoredPeerSessionIsStoredKey() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+IK-a"] = "fresh"
    let p = push(ot: "0")
    let d = data(sessions: [row("a")])
    let result = opened(p, d, dec)
    XCTAssertEqual(result, PeekOpened(text: "fresh", storedKey: true))
  }

  func testOt0InboundWithPushSenderKeyMayBeSaved() {
    let dec = FakeDecryptor()
    dec.prekeyIds["CT"] = "new"
    dec.inboundTexts["ACC+\(validSk)"] = "first"
    let p = push(ot: "0", sk: validSk, si: peer)

    // Peer known
    let d1 = data(sessions: [])
    let result1 = opened(p, d1, dec)
    XCTAssertEqual(result1, PeekOpened(text: "first", storedKey: true))

    // No peer
    let d2 = data(noPeer: true, sessions: [])
    let result2 = opened(p, d2, dec)
    XCTAssertEqual(result2, PeekOpened(text: "first", storedKey: true))
  }

  func testAStoredBodyIsNotStoredKey() {
    let dec = FakeDecryptor()
    dec.sessionTexts["P-s1"] = "olm"
    let p = push(ot: "1")
    let d = data(body: "stored text", sender: peer, sessions: [row("s1")])
    let result = opened(p, d, dec)
    XCTAssertEqual(result, PeekOpened(text: "stored text", storedKey: false))
  }

  func testNothingOpensGivesNil() {
    // ot1 with no sessionTexts
    let dec1 = FakeDecryptor()
    let p1 = push(ot: "1")
    let d1 = data(sessions: [row("s1")])
    let result1 = opened(p1, d1, dec1)
    XCTAssertNil(result1)

    // ot0 with no prekeyIds
    let dec2 = FakeDecryptor()
    let p2 = push(ot: "0")
    let d2 = data(sessions: [])
    let result2 = opened(p2, d2, dec2)
    XCTAssertNil(result2)
  }

  func testTextEqualsOpenedText() {
    let cases: [(PeekPush, PeekData, (FakeDecryptor) -> Void)] = [
      // 1
      (push(ot: "1"),
       data(sessions: [row("s1")]),
       { dec in dec.sessionTexts["P-s1"] = "hi" }),

      // 2
      (push(ot: "0"),
       data(sessions: [row("s1")]),
       { dec in
          dec.prekeyIds["CT"] = "s1"
          dec.sessionTexts["P-s1"] = "pre"
       }),

      // 3
      (push(ot: "0"),
       data(sessions: [row("a")]),
       { dec in
          dec.prekeyIds["CT"] = "new"
          dec.inboundTexts["ACC+IK-a"] = "fresh"
       }),

      // 4a
      (push(ot: "0", sk: validSk, si: peer),
       data(sessions: []),
       { dec in
          dec.prekeyIds["CT"] = "new"
          dec.inboundTexts["ACC+\(self.validSk)"] = "first"
       }),

      // 4b
      (push(ot: "0", sk: validSk, si: peer),
       data(noPeer: true, sessions: []),
       { dec in
          dec.prekeyIds["CT"] = "new"
          dec.inboundTexts["ACC+\(self.validSk)"] = "first"
       }),

      // 5
      (push(ot: "1"),
       data(body: "stored text", sender: peer, sessions: [row("s1")]),
       { dec in dec.sessionTexts["P-s1"] = "olm" }),

      // 6a nil
      (push(ot: "1"),
       data(sessions: [row("s1")]),
       { _ in }),

      // 6b nil
      (push(ot: "0"),
       data(sessions: []),
       { _ in })
    ]

    for (p, d, setup) in cases {
      let decText = FakeDecryptor()
      setup(decText)
      let decOpened = FakeDecryptor()
      setup(decOpened)

      let text = PeekCore.text(push: p, data: d, pickleKey: key, decryptor: decText)
      let opened = PeekCore.opened(push: p, data: d, pickleKey: key, decryptor: decOpened)

      if let opened = opened {
        XCTAssertEqual(text, opened.text)
      } else {
        XCTAssertNil(text)
      }
    }
  }
}

// MARK: - The save decision (PeekCore.saveRow / sealedHash, slice 3 fix round 1)

// Save only a text opened with a stored key, only for a known store peer (never
// the push si); sealed = Dart sha256 hex of the UTF-8 ciphertext (vectors from
// hashlib, the standard SHA-256 Dart package:crypto implements).
// Written from the contract (t_176cbd956f), never from the code. Draft: test_writer.
final class PeekSaveRowTests: XCTestCase {
  let peer = "6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f"
  let other = "0a9b8c7d-6e5f-4a3b-8c2d-1e0f9a8b7c6d"
  func push(ct: String = "AwogQ+/xyz==", si: String? = nil) -> PeekPush {
    var u: [AnyHashable: Any] = ["encrypted": "true", "message_id": "m1", "conversation_id": "c1", "user_id": "me", "ct": ct, "ot": "0"]
    if let si = si { u["si"] = si }
    return PeekPush(userInfo: u)!
  }
  func data(peer p: String?) -> PeekData {
    PeekData(ownerId: "me", peerUserId: p, storedBody: nil, account: "ACC", sessions: [])
  }

  func testAStoredKeyTextIsSavedWithTheStorePeerAndTheCiphertextHash() {
    let r = PeekCore.saveRow(push: push(), data: data(peer: peer), opened: PeekOpened(text: "merhaba", storedKey: true))
    XCTAssertEqual(r?.peerUserId, peer)
    XCTAssertEqual(r?.body, "merhaba")
    XCTAssertEqual(r?.sealed, "71722cc5f9acf0dbcd5a3dafeee05b7a4b508564b39edc2914fdf91b8d7a55f7")
  }

  func testATextNotOpenedWithAStoredKeyIsNeverSaved() {
    let r1 = PeekCore.saveRow(push: push(si: peer), data: data(peer: peer), opened: PeekOpened(text: "first", storedKey: false))
    XCTAssertNil(r1)
    let r2 = PeekCore.saveRow(push: push(si: peer), data: data(peer: peer), opened: nil)
    XCTAssertNil(r2)
  }

  func testTheSenderIsTheStorePeerEvenWhenThePushSenderIdDiffers() {
    let r = PeekCore.saveRow(push: push(si: other), data: data(peer: peer), opened: PeekOpened(text: "test", storedKey: true))
    XCTAssertEqual(r?.peerUserId, peer)
    XCTAssertNotEqual(r?.peerUserId, other)
  }

  func testNoKnownPeerIsNeverSavedEvenWithAStoredKey() {
    let r1 = PeekCore.saveRow(push: push(si: peer), data: data(peer: nil), opened: PeekOpened(text: "x", storedKey: true))
    XCTAssertNil(r1)
    let r2 = PeekCore.saveRow(push: push(si: nil), data: data(peer: nil), opened: PeekOpened(text: "x", storedKey: true))
    XCTAssertNil(r2)
  }

  func testSealedHashIsTheDartSha256HexOfTheUtf8Ciphertext() {
    XCTAssertEqual(PeekCore.sealedHash("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    XCTAssertEqual(PeekCore.sealedHash(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    XCTAssertEqual(PeekCore.sealedHash("Günaydın 🔒"), "3b874d5e72d79187fa863a851df66557e16116892f21f00d5f13ed76bc173c4a")
    XCTAssertEqual(PeekCore.sealedHash("AwogQ+/xyz=="), "71722cc5f9acf0dbcd5a3dafeee05b7a4b508564b39edc2914fdf91b8d7a55f7")
  }
}

// MARK: - PeekCore.reaction / PeekReactionPush (written from the contract)

final class PeekReactionTests: XCTestCase {
  let key: [UInt8] = Array(repeating: 9, count: 32)
  let reactor = "11111111-2222-3333-4444-555555555555"
  let intruder = "99999999-2222-3333-4444-555555555555"

  func info(ot: String = "1") -> [AnyHashable: Any] {
    [
      "kind": "reaction", "reactor_id": reactor, "encrypted": "true", "message_id": "m1",
      "conversation_id": "c1", "user_id": "me", "ct": "CT", "ot": ot,
    ]
  }

  func push(ot: String = "1") -> PeekReactionPush {
    PeekReactionPush(userInfo: info(ot: ot))!
  }

  func row(_ id: String, peer: String? = nil) -> PeekSessionRow {
    PeekSessionRow(sessionId: id, peerUserId: peer ?? reactor, identityKey: "IK-\(id)", pickle: "P-\(id)")
  }

  func data(
    owner: String? = "me", peer: String?? = nil, body: String? = "Günaydın",
    sessions: [PeekSessionRow] = [], sender: String? = "me", special: Bool = false
  ) -> PeekData {
    PeekData(ownerId: owner, peerUserId: peer ?? reactor, storedBody: body, account: "ACC", sessions: sessions, storedSenderId: sender, storedSpecial: special)
  }

  func reaction(_ p: PeekReactionPush, _ d: PeekData, _ dec: FakeDecryptor) -> (emoji: String, quote: String?)? {
    PeekCore.reaction(push: p, data: d, pickleKey: key, decryptor: dec)
  }

  /// A decryptor whose only peer session s1 opens the reaction to a thumbs up.
  func opening() -> FakeDecryptor {
    let dec = FakeDecryptor()
    dec.reactionTexts = ["P-s1": "👍"]
    return dec
  }

  // MARK: PeekReactionPush(userInfo:)

  func testAReactionPushWithAllKeysIsRead() {
    let p = push(ot: "0")
    XCTAssertEqual(p.reactorId, reactor)
    XCTAssertEqual(p.push.messageId, "m1")
    XCTAssertEqual(p.push.userId, "me")
    XCTAssertEqual(p.push.olmType, 0)
  }

  func testAPushThatIsNotAReactionIsNil() {
    for kind in ["message", "", "Reaction", "reactions"] {
      var p = info()
      p["kind"] = kind
      XCTAssertNil(PeekReactionPush(userInfo: p), "kind=\(kind)")
    }
    var noKind = info()
    noKind.removeValue(forKey: "kind")
    XCTAssertNil(PeekReactionPush(userInfo: noKind), "without kind")
  }

  func testAReactionPushWithABadReactorIdIsNil() {
    for bad in ["", "not-a-uuid", "11111111-2222-3333-4444-55555555555", "11111111222233334444555555555555"] {
      var p = info()
      p["reactor_id"] = bad
      XCTAssertNil(PeekReactionPush(userInfo: p), "reactor_id=\(bad)")
    }
    var missing = info()
    missing.removeValue(forKey: "reactor_id")
    XCTAssertNil(PeekReactionPush(userInfo: missing), "without reactor_id")
    var number = info()
    number["reactor_id"] = 5
    XCTAssertNil(PeekReactionPush(userInfo: number), "reactor_id as a number")
  }

  func testAReactionPushWithoutTheEncryptedKeysIsNil() {
    for k in ["ct", "ot", "encrypted"] {
      var p = info()
      p.removeValue(forKey: k)
      XCTAssertNil(PeekReactionPush(userInfo: p), "without \(k)")
    }
    var plain = info()
    plain["encrypted"] = "false"
    XCTAssertNil(PeekReactionPush(userInfo: plain), "encrypted=false")
  }

  // MARK: PeekCore.reaction: who

  func testAnotherOwnersStoreGivesNilWithoutOlm() {
    for owner in ["someone-else", nil] as [String?] {
      let dec = opening()
      XCTAssertNil(reaction(push(), data(owner: owner, sessions: [row("s1")]), dec), "owner \(owner ?? "nil")")
      XCTAssertTrue(dec.log.isEmpty, "\(dec.log)")
    }
  }

  func testNoPeerGivesNilWithoutOlm() {
    let dec = opening()
    XCTAssertNil(reaction(push(), data(peer: .some(nil), sessions: [row("s1")]), dec))
    XCTAssertTrue(dec.log.isEmpty, "\(dec.log)")
  }

  func testAReactorThatIsNotTheStoredPeerGivesNilWithoutOlm() {
    // The store's partner is the intruder; the push claims the reaction is from `reactor`.
    let dec = FakeDecryptor()
    dec.reactionTexts = ["P-s1": "👍", "P-s9": "😈"]
    let d = data(peer: .some(intruder), sessions: [row("s1"), row("s9", peer: intruder)])
    XCTAssertNil(reaction(push(), d, dec))
    XCTAssertNil(reaction(push(ot: "0"), d, dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("reaction") || $0.hasPrefix("decrypt") || $0.hasPrefix("inbound") }, "\(dec.log)")
  }

  // MARK: PeekCore.reaction: which session

  func testNormalReactionTriesOnlyThePeersSessionsInOrderAndTheFirstEmojiWins() {
    let dec = FakeDecryptor()
    dec.reactionTexts = ["P-s9": "😈", "P-s2": "👍", "P-s3": "❤️"]
    let sessions = [row("s1"), row("s9", peer: intruder), row("s2"), row("s3")]
    XCTAssertEqual(reaction(push(ot: "1"), data(sessions: sessions), dec)?.emoji, "👍")
    XCTAssertEqual(dec.log, ["reaction P-s1 m1 \(reactor) 1", "reaction P-s2 m1 \(reactor) 1"])
    XCTAssertEqual(dec.seenKeys, [key, key], "the pickle key is passed through")
  }

  func testNormalReactionThatNoSessionOpensGivesNil() {
    let dec = FakeDecryptor()
    dec.inboundTexts = ["ACC+IK-s1": "👍"]
    XCTAssertNil(reaction(push(ot: "1"), data(sessions: [row("s1"), row("s2")]), dec))
    XCTAssertNil(reaction(push(ot: "1"), data(sessions: []), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("inbound") || $0.hasPrefix("decrypt ") }, "\(dec.log)")
  }

  func testPreKeyReactionUsesOnlyTheStoredSessionWithThatId() {
    let dec = FakeDecryptor()
    dec.prekeyIds = ["CT": "s2"]
    dec.reactionTexts = ["P-s1": "🙃", "P-s2": "🎉"]
    dec.inboundTexts = ["ACC+IK-s1": "🙃", "ACC+IK-s2": "🙃"]
    XCTAssertEqual(reaction(push(ot: "0"), data(sessions: [row("s1"), row("s2")]), dec)?.emoji, "🎉")
    XCTAssertEqual(dec.log, ["prekey CT", "reaction P-s2 m1 \(reactor) 0"])
  }

  func testPreKeyReactionWithoutAStoredSessionGivesNilAndNeverOpensInbound() {
    for sid in [nil, "s7"] as [String?] {
      let dec = FakeDecryptor()
      if let sid = sid { dec.prekeyIds = ["CT": sid] }
      dec.reactionTexts = ["P-s1": "🙃"]
      dec.inboundTexts = ["ACC+IK-s1": "🙃", "ACC+IK-s7": "🙃"]
      XCTAssertNil(reaction(push(ot: "0"), data(sessions: [row("s1")]), dec), "session id \(sid ?? "nil")")
      XCTAssertEqual(dec.log, ["prekey CT"], "session id \(sid ?? "nil")")
    }
  }

  func testPreKeyReactionForAnotherPeersSessionGivesNil() {
    let dec = FakeDecryptor()
    dec.prekeyIds = ["CT": "s9"]
    dec.reactionTexts = ["P-s9": "😈"]
    XCTAssertNil(reaction(push(ot: "0"), data(sessions: [row("s1"), row("s9", peer: intruder)]), dec))
    XCTAssertFalse(dec.log.contains { $0.hasPrefix("reaction") || $0.hasPrefix("inbound") }, "\(dec.log)")
  }

  // MARK: PeekCore.reaction: the quote

  func quote(body: String?, sender: String? = "me") -> String? {
    let r = reaction(push(), data(body: body, sessions: [row("s1")], sender: sender), opening())
    XCTAssertEqual(r?.emoji, "👍", "the emoji is shown whatever the quote is (body \(body ?? "nil"))")
    return r?.quote
  }

  func testMyOwnStoredMessageIsTheQuote() {
    XCTAssertEqual(quote(body: "Günaydın"), "Günaydın")
  }

  func testAMessageNotSentByTheOwnerIsNeverQuoted() {
    for sender in [reactor, intruder, nil] as [String?] {
      XCTAssertNil(quote(body: "Günaydın", sender: sender), "sender \(sender ?? "nil")")
    }
  }

  // A poll, a contact ("name\nphone") or a place (address) is stored as plain body: never quoted.
  // Red if PeekCore.reaction ignores PeekData.storedSpecial.
  func testAStoredPollContactOrPlaceIsNeverQuoted() {
    let r = reaction(push(), data(body: "Ayse\n+90 555 0100", sessions: [row("s1")], special: true), opening())
    XCTAssertEqual(r?.emoji, "👍")
    XCTAssertNil(r?.quote)
  }

  func testStoredSpecialDefaultsToFalseAndAPlainRowKeepsItsQuote() {
    XCTAssertFalse(data().storedSpecial)
    let r = reaction(push(), data(body: "Günaydın", sessions: [row("s1")], special: false), opening())
    XCTAssertEqual(r?.quote, "Günaydın")
  }

  func testThePlaceholderNoBodyOrABlankBodyIsNotQuoted() {
    for body in [PeekCore.lockedPlaceholder, nil, "", "   ", "\n\t "] as [String?] {
      XCTAssertNil(quote(body: body), "body \(body.map { "[\($0)]" } ?? "nil")")
    }
  }

  func testAQuoteOfSixtyCharactersIsKeptWhole() {
    let sixty = String(repeating: "a", count: 60)
    XCTAssertEqual(quote(body: sixty), sixty)
  }

  func testALongerQuoteIsCutToSixtyCharactersPlusAnEllipsis() {
    let a = String(repeating: "a", count: 60)
    XCTAssertEqual(quote(body: a + "b"), a + "…")
    XCTAssertEqual(quote(body: a + String(repeating: "c", count: 200)), a + "…")
  }

  func testTheCutNeverSplitsAnEmoji() {
    // 61 Characters; the 60th is one skin-tone emoji (two scalars, eight UTF-8 bytes).
    let a59 = String(repeating: "a", count: 59)
    XCTAssertEqual(quote(body: a59 + "👍🏽" + "b"), a59 + "👍🏽" + "…")
    // 61 family emoji: each is one Character of seven scalars (joined by ZWJ).
    let family = "👨‍👩‍👧‍👦"
    let cut = quote(body: String(repeating: family, count: 61))
    XCTAssertEqual(cut, String(repeating: family, count: 60) + "…")
    XCTAssertEqual(cut?.count, 61)
    // 60 flags (each two regional-indicator scalars) are kept whole.
    let flags = String(repeating: "🇹🇷", count: 60)
    XCTAssertEqual(quote(body: flags), flags)
  }
}

/// The reaction notification text must equal Android's reaction_* strings (values/ and values-tr/), in InstantPush.reactionText's case order.
final class PeekReactionTextTests: XCTestCase {
  func text(_ e: String?, _ q: String? = nil, _ k: String? = nil, tr: Bool) -> String {
    PeekCore.reactionText(emoji: e, quote: q, quoteKind: k, turkish: tr)
  }

  // Red if the generic text is wrong or the emoji-less guard is dropped.
  func testNoEmojiGivesTheGenericText() {
    XCTAssertEqual(text(nil, tr: false), "New reaction to your message")
    XCTAssertEqual(text(nil, tr: true), "Mesajınıza yeni tepki")
  }

  // Red if an empty emoji is treated as an emoji ("Reacted  to your message").
  func testAnEmptyEmojiGivesTheGenericTextEvenWithAQuote() {
    XCTAssertEqual(text("", "hi", "photo", tr: false), "New reaction to your message")
    XCTAssertEqual(text("", "hi", "photo", tr: true), "Mesajınıza yeni tepki")
  }

  // Red for `emoji != nil` or `true` (empty counts), and for `false` or `emoji == nil` (a real emoji does not).
  func testOnlyANonEmptyEmojiNamesTheSender() {
    XCTAssertFalse(PeekCore.reactionNamesSender(emoji: nil))
    XCTAssertFalse(PeekCore.reactionNamesSender(emoji: ""))
    XCTAssertTrue(PeekCore.reactionNamesSender(emoji: "👍"))
  }

  // Red if the quote text, quote marks or emoji position differ.
  func testAnEmojiWithAQuoteNamesTheQuote() {
    XCTAssertEqual(text("👍", "Günaydın", tr: false), "Reacted 👍 to: \"Günaydın\"")
    XCTAssertEqual(text("👍", "Günaydın", tr: true), "\"Günaydın\" mesajınıza 👍 tepkisini verdi")
  }

  // Red if the quote does not win over the media kind (case order).
  func testAQuoteWinsOverTheMediaKind() {
    XCTAssertEqual(text("👍", "hi", "photo", tr: false), "Reacted 👍 to: \"hi\"")
    XCTAssertEqual(text("👍", "hi", "photo", tr: true), "\"hi\" mesajınıza 👍 tepkisini verdi")
  }

  // Red if an empty quote is used instead of falling through to the kind.
  func testAnEmptyQuoteFallsThroughToTheKind() {
    XCTAssertEqual(text("👍", "", "video", tr: false), "Reacted 👍 to your video")
  }

  // Red if "photo" maps to another media word.
  func testPhoto() {
    XCTAssertEqual(text("❤️", nil, "photo", tr: false), "Reacted ❤️ to your photo")
    XCTAssertEqual(text("❤️", nil, "photo", tr: true), "Fotoğrafınıza ❤️ tepkisini verdi")
  }

  // Red if "video" maps to another media word.
  func testVideo() {
    XCTAssertEqual(text("❤️", nil, "video", tr: false), "Reacted ❤️ to your video")
    XCTAssertEqual(text("❤️", nil, "video", tr: true), "Videonuza ❤️ tepkisini verdi")
  }

  // Red if "sticker" maps to another media word.
  func testSticker() {
    XCTAssertEqual(text("❤️", nil, "sticker", tr: false), "Reacted ❤️ to your sticker")
    XCTAssertEqual(text("❤️", nil, "sticker", tr: true), "Çıkartmanıza ❤️ tepkisini verdi")
  }

  // Red if "voice" maps to another media word.
  func testVoice() {
    XCTAssertEqual(text("❤️", nil, "voice", tr: false), "Reacted ❤️ to your voice message")
    XCTAssertEqual(text("❤️", nil, "voice", tr: true), "Sesli mesajınıza ❤️ tepkisini verdi")
  }

  // Red if "file" maps to another media word.
  func testFile() {
    XCTAssertEqual(text("❤️", nil, "file", tr: false), "Reacted ❤️ to your file")
    XCTAssertEqual(text("❤️", nil, "file", tr: true), "Dosyanıza ❤️ tepkisini verdi")
  }

  // Red if nil or an unknown kind does not fall back to "your message".
  func testEmojiOnlyAndUnknownKindsSayYourMessage() {
    for k in [nil, "", "text", "gif"] as [String?] {
      XCTAssertEqual(text("🔥", nil, k, tr: false), "Reacted 🔥 to your message", "kind \(k ?? "nil")")
      XCTAssertEqual(text("🔥", nil, k, tr: true), "Mesajınıza 🔥 tepkisini verdi", "kind \(k ?? "nil")")
    }
  }
}

/// PeekCore.plainReactionBody for a plain (not encrypted) reaction push: a group push names the sender with or without an emoji, as Android does.
final class PeekPlainReactionBodyTests: XCTestCase {
  let generic = "New reaction to your message"
  let genericTr = "Mesajınıza yeni tepki"

  func body(_ info: [AnyHashable: Any], tr: Bool = false) -> String {
    PeekCore.plainReactionBody(userInfo: info, turkish: tr)
  }

  // Red if the sender prefix is gated on a non-empty emoji (the original bug).
  func testGroupWithoutEmojiNamesTheSender() {
    XCTAssertEqual(body(["sender": "Ayşe"]), "Ayşe: \(generic)")
    XCTAssertEqual(body(["sender": "Ayşe"], tr: true), "Ayşe: \(genericTr)")
  }

  // Red if an empty emoji is treated as a real one, or drops the prefix.
  func testGroupWithEmptyEmojiNamesTheSender() {
    XCTAssertEqual(body(["sender": "Ayşe", "e": ""]), "Ayşe: \(generic)")
    XCTAssertEqual(body(["sender": "Ayşe", "e": ""], tr: true), "Ayşe: \(genericTr)")
  }

  // Red if the emoji text is lost or the prefix is not added.
  func testGroupWithEmojiNamesTheSender() {
    XCTAssertEqual(body(["sender": "Ayşe", "e": "👍"]), "Ayşe: Reacted 👍 to your message")
    XCTAssertEqual(body(["sender": "Ayşe", "e": "👍"], tr: true), "Ayşe: Mesajınıza 👍 tepkisini verdi")
  }

  // Red if the quote / quote kind are not read from "q" / "qk".
  func testGroupWithQuoteAndKind() {
    XCTAssertEqual(body(["sender": "Ayşe", "e": "👍", "q": "hi"]), "Ayşe: Reacted 👍 to: \"hi\"")
    XCTAssertEqual(body(["sender": "Ayşe", "e": "👍", "qk": "photo"]), "Ayşe: Reacted 👍 to your photo")
  }

  // Red if a 1:1 push gets a prefix (": text" or a name).
  func testOneToOneHasNoPrefix() {
    XCTAssertEqual(body([:]), generic)
    XCTAssertEqual(body([:], tr: true), genericTr)
    XCTAssertEqual(body(["e": "👍"]), "Reacted 👍 to your message")
    XCTAssertEqual(body(["e": "👍"], tr: true), "Mesajınıza 👍 tepkisini verdi")
  }

  // Red if the empty-sender guard is dropped (": text").
  func testEmptySenderHasNoPrefix() {
    XCTAssertEqual(body(["sender": ""]), generic)
    XCTAssertEqual(body(["sender": "", "e": "👍"]), "Reacted 👍 to your message")
    XCTAssertEqual(body(["sender": ""], tr: true), genericTr)
  }

  // Red if the sender is read with a cast that stringifies non-Strings ("42: ...").
  func testNonStringSenderHasNoPrefix() {
    XCTAssertEqual(body(["sender": 42]), generic)
    XCTAssertEqual(body(["sender": 42, "e": "👍"]), "Reacted 👍 to your message")
  }

  // Red if the 1000-character cut is removed or changed.
  func testLongBodyIsCutToTheFirst1000Characters() {
    let long = String(repeating: "a", count: 2000)
    let out = body(["sender": "Ayşe", "e": "👍", "q": long])
    XCTAssertEqual(out.count, 1000)
    XCTAssertTrue(out.hasPrefix("Ayşe: Reacted 👍 to: \"aaa"))
  }
}

/// A locked group message (ot 2) and a reaction to one: opened with the session the phone holds or with the key that came in the push, and only as the named sender's.
final class PeekGroupTests: XCTestCase {
  let ann = "11111111-1111-4111-8111-111111111111"
  let cat = "55555555-5555-4555-8555-555555555555"
  let mid = "33333333-3333-4333-8333-333333333333"
  let sk = String(repeating: "A", count: 43)

  func info(_ more: [AnyHashable: Any] = [:]) -> [AnyHashable: Any] {
    let base: [AnyHashable: Any] = [
      "encrypted": "true", "message_id": mid, "conversation_id": "g", "user_id": "me",
      "ct": "SESSION:CT", "ot": "2", "si": ann,
    ]
    return base.merging(more) { $1 }
  }

  func data(peer: String? = nil, held: String? = nil, sessions: [PeekSessionRow] = [], body: String? = nil, sender: String? = nil) -> PeekData {
    PeekData(ownerId: "me", peerUserId: peer, storedBody: body, account: "ACC", sessions: sessions, storedSenderId: sender, groupHeld: held)
  }

  func opened(_ more: [AnyHashable: Any], _ d: PeekData, _ dec: FakeDecryptor) -> PeekOpened? {
    PeekCore.opened(push: PeekPush(userInfo: info(more))!, data: d, pickleKey: [7], decryptor: dec)
  }

  func testThePushNamesItsSession() {
    XCTAssertEqual(PeekPush(userInfo: info())?.groupSession, "SESSION")
    XCTAssertNil(PeekPush(userInfo: info(["ot": "1"]))?.groupSession)
    let p = PeekPush(userInfo: info(["gk": "KEY", "gt": "0"]))
    XCTAssertEqual(p?.groupKey, "KEY")
    XCTAssertEqual(p?.groupKeyType, 0)
    XCTAssertNil(PeekPush(userInfo: info(["gk": "KEY", "gt": "2"]))?.groupKeyType)
  }

  func testAHeldSessionOpensItAndItIsSavedUnderItsSender() {
    let dec = FakeDecryptor()
    dec.groupTexts = ["HELD": "hello all"]
    let d = data(held: "HELD")
    let o = opened([:], d, dec)
    XCTAssertEqual(o?.text, "hello all")
    XCTAssertEqual(dec.log, ["group HELD g \(ann) \(mid) -"])
    let row = PeekCore.saveRow(push: PeekPush(userInfo: info())!, data: d, opened: o)
    XCTAssertEqual(row?.peerUserId, ann)
    XCTAssertEqual(row?.body, "hello all")
  }

  func testAKeyThatCameAlongIsUsedOnlyWhenNoneIsHeld() {
    let row = PeekSessionRow(sessionId: "s", peerUserId: ann, identityKey: "IK", pickle: "P")
    let dec = FakeDecryptor()
    dec.groupKeys = ["P": "CAME", "ACC+\(sk)": "FIRST"]
    dec.groupTexts = ["CAME": "one", "FIRST": "two"]
    dec.prekeyIds = ["KEY": "new"]
    XCTAssertEqual(opened(["gk": "KEY", "gt": "1"], data(sessions: [row]), dec)?.text, "one")
    XCTAssertEqual(opened(["gk": "KEY", "gt": "0", "sk": sk], data(), dec)?.text, "two", "the first contact")
    XCTAssertNil(opened(["gk": "KEY", "gt": "0"], data(), dec), "no sender key")
    XCTAssertNil(opened(["gk": "KEY", "gt": "1"], data(held: "OTHER", sessions: [row]), dec), "the held one decides")
    XCTAssertNil(opened([:], data(sessions: [row]), dec), "no key came")
  }

  func testNeverInAPrivateChatOrWithoutASender() {
    let dec = FakeDecryptor()
    dec.groupTexts = ["HELD": "x"]
    XCTAssertNil(opened([:], data(peer: ann, held: "HELD"), dec))
    XCTAssertNil(opened(["si": ""], data(held: "HELD"), dec))
    XCTAssertNil(opened(["si": "ann"], data(held: "HELD"), dec))
    XCTAssertEqual(dec.log, [])
  }

  func testAStoredRowIsShownOnlyWhenTheNamedSenderSentIt() {
    let dec = FakeDecryptor()
    XCTAssertEqual(opened([:], data(body: "stored", sender: ann), dec)?.text, "stored")
    XCTAssertNil(opened([:], data(body: "stored", sender: cat), dec))
  }

  func testAReactionOpensWithTheReactorsSession() {
    let dec = FakeDecryptor()
    dec.groupTexts = ["HELD": "👍"]
    let p = PeekReactionPush(userInfo: info(["kind": "reaction", "reactor_id": cat, "si": ""]))!
    let r = PeekCore.reaction(push: p, data: data(held: "HELD", body: "my words", sender: "me"), pickleKey: [7], decryptor: dec)
    XCTAssertEqual(r?.emoji, "👍")
    XCTAssertEqual(r?.quote, "my words")
    XCTAssertEqual(dec.log, ["group HELD g \(cat) \(mid) \(cat)"])
    XCTAssertNil(PeekCore.reaction(push: p, data: data(), pickleKey: [7], decryptor: dec), "no session here")
    XCTAssertNil(PeekCore.reaction(push: p, data: data(peer: cat, held: "HELD"), pickleKey: [7], decryptor: dec), "a private chat")
  }
}

// The save decision for a chat with no row (first private message). Written from the contract.
final class PeekSaveRowUnknownChatTests: XCTestCase {
  let peer = "6f1c2a4e-8b3d-4c5e-9f70-1a2b3c4d5e6f"
  let sealed = "71722cc5f9acf0dbcd5a3dafeee05b7a4b508564b39edc2914fdf91b8d7a55f7"

  func save(ot: String = "0", si: String?, hasRow: Bool = false, text: String? = "merhaba", storedKey: Bool) -> (peerUserId: String, body: String, sealed: String)? {
    var u: [AnyHashable: Any] = ["encrypted": "true", "message_id": "m1", "conversation_id": "c1", "user_id": "me", "ct": "AwogQ+/xyz==", "ot": ot]
    if let si = si { u["si"] = si }
    let d = PeekData(ownerId: "me", peerUserId: nil, storedBody: nil, account: "ACC", sessions: [], hasChatRow: hasRow)
    let o: PeekOpened? = text.map { PeekOpened(text: $0, storedKey: storedKey) }
    return PeekCore.saveRow(push: PeekPush(userInfo: u)!, data: d, opened: o)
  }

  func testNoRowFirstMessageIsSavedUnderThePushSender() {
    for k in [false, true] {
      let r = save(si: peer, storedKey: k)
      XCTAssertNotNil(r, "k=\(k)")
      XCTAssertEqual(r?.peerUserId, peer, "k=\(k)")
      XCTAssertEqual(r?.body, "merhaba", "k=\(k)")
      XCTAssertEqual(r?.sealed, sealed, "k=\(k)")
    }
  }

  func testNoRowWithoutAValidSenderIdIsNil() {
    for k in [false, true] {
      for si in [nil, "bob"] as [String?] {
        let r = save(si: si, storedKey: k)
        XCTAssertNil(r, "k=\(k), si=\(String(describing: si))")
      }
    }
  }

  func testNoRowUnopenedIsNil() {
    for k in [false, true] {
      for ot in ["0", "1"] {
        let r = save(ot: ot, si: peer, text: nil, storedKey: k)
        XCTAssertNil(r, "k=\(k), ot=\(ot)")
      }
    }
  }

  func testNoRowNormalMessageIsNil() {
    for k in [false, true] {
      let r = save(ot: "1", si: peer, storedKey: k)
      XCTAssertNil(r, "k=\(k)")
    }
  }

  func testAGroupIsNil() {
    for k in [false, true] {
      for ot in ["0", "1"] {
        let r = save(ot: ot, si: peer, hasRow: true, storedKey: k)
        XCTAssertNil(r, "k=\(k), ot=\(ot)")
      }
    }
  }
}
