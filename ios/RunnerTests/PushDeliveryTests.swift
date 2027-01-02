import XCTest
@testable import Runner
import Foundation
import ObjectiveC

// Runs ONLY on macOS (GitHub CI job `ios`, step "Native iOS tests (simulator)").
//
// PushDelivery (the push delivery logic; PushDelivery.swift is also compiled into this test target, since an app extension cannot be imported). Written from the contract, never from the implementation.

final class PushDeliveryTests: XCTestCase {
  // MARK: - Fixtures

  let now = Date(timeIntervalSince1970: 1_767_225_600)
  var nowS: Int { Int(now.timeIntervalSince1970) }

  func item(token: String = "tok-1",
            expiresAt: Int? = nil,
            userId: String = "u-1",
            url: String = "https://ref.sis.test",
            key: String = "pk-1") -> DeliveryItem {
    DeliveryItem(accessToken: token,
                 expiresAt: expiresAt ?? nowS + 3600,
                 userId: userId,
                 url: url,
                 key: key)
  }

  let push: [AnyHashable: Any] = ["conversation_id": "c-1",
                                  "user_id": "u-1",
                                  "message_id": "m-1"]

  func with(_ k: String, _ v: Any?) -> [AnyHashable: Any] {
    var p = push
    if let v = v { p[k] = v } else { p.removeValue(forKey: k) }
    return p
  }

  // MARK: - Fakes

  final class FakeReader: DeliveryReading {
    var item: DeliveryItem?
    var reads = 0
    init(_ item: DeliveryItem?) { self.item = item }
    func read() -> DeliveryItem? { reads += 1; return item }
  }

  final class FakeCaller: DeliveryCalling {
    var sent: [URLRequest] = []
    var pending: [() -> Void] = []
    var cancels = 0
    func send(_ request: URLRequest, completion: @escaping () -> Void) {
      sent.append(request)
      pending.append(completion)
    }
    func cancel() { cancels += 1 }
    func finishAll() {
      let p = pending
      pending = []
      p.forEach { $0() }
    }
  }

  /// Wall-clock wait for an async completion. It only runs out when a test fails, so it is set to the extension's real budget (about 30 s), not to how fast the stub answers: on CI the simulator stalls for seconds (trivial tests took 3-6 s).
  static let asyncWait: TimeInterval = 30

  // MARK: - Fakes: StubProtocol

  final class StubProtocol: URLProtocol {
    enum Mode { case fail, answer500, hang }
    static var mode: Mode = .fail
    /// URLs whose loading started. Each test sends a unique URL and counts only its own, so a late start from an earlier test's cancelled task cannot change the count.
    static let lock = NSLock()
    static var started: [URL] = []
    static func starts(of url: URL?) -> Int {
      lock.lock(); defer { lock.unlock() }
      return started.filter { $0 == url }.count
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
      if let u = request.url { StubProtocol.lock.lock(); StubProtocol.started.append(u); StubProtocol.lock.unlock() }
      switch StubProtocol.mode {
      case .fail:
        client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
      case .answer500:
        let r = HTTPURLResponse(url: request.url!,
                                statusCode: 500,
                                httpVersion: "HTTP/1.1",
                                headerFields: nil)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
      case .hang:
        break
      }
    }

    override func stopLoading() {}
  }

  // MARK: - Fakes: Stub helper

  func stub(_ mode: StubProtocol.Mode) {
    StubProtocol.mode = mode
    StubProtocol.lock.lock(); StubProtocol.started = []; StubProtocol.lock.unlock()
    let cls: AnyClass = URLSessionConfiguration.self
    let real = class_getClassMethod(cls, NSSelectorFromString("ephemeralSessionConfiguration"))!
    let fake = class_getClassMethod(cls, #selector(URLSessionConfiguration.sis_stubbedEphemeral))!
    method_exchangeImplementations(real, fake)
    addTeardownBlock { method_exchangeImplementations(real, fake) }
  }

  // MARK: - Tests

  func testConstants() {
    XCTAssertEqual(PushDelivery.timeout, 5)
    XCTAssertEqual(PushDelivery.expirySlack, 30)
  }

  func testGoodPushAndItem() throws {
    let req = try XCTUnwrap(PushDelivery.request(userInfo: push, now: now, item: item()))
    XCTAssertEqual(req.url?.absoluteString, "https://ref.sis.test/rest/v1/rpc/mark_delivered")
    XCTAssertEqual(req.httpMethod, "POST")
    XCTAssertEqual(req.value(forHTTPHeaderField: "apikey"), "pk-1")
    XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer tok-1")
    XCTAssertEqual(req.timeoutInterval, 5)

    let bodyData = try XCTUnwrap(req.httpBody)
    let json = try JSONSerialization.jsonObject(with: bodyData, options: []) as? [String: Any]
    XCTAssertEqual(json?.count, 2)
    XCTAssertEqual(json?["conversation"] as? String, "c-1")
    XCTAssertTrue(json?["up_to"] is NSNull)
  }

  func testNoItem() {
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: nil))
  }

  func testKindReaction() {
    let p = with("kind", "reaction")
    XCTAssertNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testConversationIdMissing() {
    let p = with("conversation_id", nil)
    XCTAssertNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testConversationIdEmpty() {
    let p = with("conversation_id", "")
    XCTAssertNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testUserIdMissing() {
    let p = with("user_id", nil)
    XCTAssertNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testUserIdDifferent() {
    let p = with("user_id", "u-2")
    XCTAssertNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testExpiryWithin30SecondsIsSkippedAndJustAfterIsSent() {
    let p = item(expiresAt: nowS + 30)
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: p))
    let p2 = item(expiresAt: nowS + 31)
    XCTAssertNotNil(PushDelivery.request(userInfo: push, now: now, item: p2))
  }

  func testExpired() {
    let p = item(expiresAt: nowS - 1)
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: p))
  }

  func testHttpUrlIsSkipped() {
    let p = item(url: "http://ref.sis.test")
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: p))
  }

  func testEmptyKeyIsSkipped() {
    let p = item(key: "")
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: p))
  }

  func testNonReactionKindIsNotSkipped() {
    let p = with("kind", "message")
    XCTAssertNotNil(PushDelivery.request(userInfo: p, now: now, item: item()))
  }

  func testForeignActionUrlIgnored() {
    let p = with("action_url", "https://evil.mail.test/functions/v1/notification-action")
    let req = try! XCTUnwrap(PushDelivery.request(userInfo: p, now: now, item: item()))
    XCTAssertEqual(req.url?.host, "ref.sis.test")
  }

  func testRunSendsOnceAndCompletesOnce() {
    let reader = FakeReader(item())
    let caller = FakeCaller()
    var done = 0
    PushDelivery.run(userInfo: push, now: now, reader: reader, caller: caller) { done += 1 }
    XCTAssertEqual(caller.sent.count, 1)
    XCTAssertEqual(caller.sent.first?.url?.absoluteString,
                   "https://ref.sis.test/rest/v1/rpc/mark_delivered")
    XCTAssertEqual(done, 0)
    caller.finishAll()
    XCTAssertEqual(done, 1)
  }

  func testRunWithSkipCallsCompletionOnce() {
    let reader = FakeReader(nil)
    let caller = FakeCaller()
    let e = expectation(description: "completion")
    e.expectedFulfillmentCount = 1
    e.assertForOverFulfill = true
    PushDelivery.run(userInfo: push, now: now, reader: reader, caller: caller) { e.fulfill() }
    wait(for: [e], timeout: Self.asyncWait)
    XCTAssertTrue(caller.sent.isEmpty)
  }

  func testURLSessionDeliveryCallerErrorSwallowed() {
    stub(.fail)
    let caller = URLSessionDeliveryCaller()
    let req = URLRequest(url: URL(string: "https://ref.sis.test/rest/v1/rpc/mark_delivered?test=\(UUID().uuidString)")!)
    let e = expectation(description: "completion")
    e.assertForOverFulfill = true
    caller.send(req) { e.fulfill() }
    wait(for: [e], timeout: Self.asyncWait)
    XCTAssertEqual(StubProtocol.starts(of: req.url), 1, "this test's request must reach the stub exactly once, never the network")
  }

  func testURLSessionDeliveryCallerAnswerSwallowed() {
    stub(.answer500)
    let caller = URLSessionDeliveryCaller()
    let req = URLRequest(url: URL(string: "https://ref.sis.test/rest/v1/rpc/mark_delivered?test=\(UUID().uuidString)")!)
    let e = expectation(description: "completion")
    e.assertForOverFulfill = true
    caller.send(req) { e.fulfill() }
    wait(for: [e], timeout: Self.asyncWait)
    XCTAssertEqual(StubProtocol.starts(of: req.url), 1, "this test's request must reach the stub exactly once, never the network")
  }

  func testURLSessionDeliveryCallerCancelCompletesOnce() {
    stub(.hang)
    let caller = URLSessionDeliveryCaller()
    let req = URLRequest(url: URL(string: "https://ref.sis.test/rest/v1/rpc/mark_delivered?test=\(UUID().uuidString)")!)
    let e = expectation(description: "completion")
    e.assertForOverFulfill = true
    caller.send(req) { e.fulfill() }
    caller.cancel()
    caller.cancel()
    wait(for: [e], timeout: Self.asyncWait)
  }

  func testRedirectRefused() {
    let c = URLSessionDeliveryCaller()
    let s = URLSession(configuration: .ephemeral)
    let task = s.dataTask(with: URL(string: "https://ref.sis.test/a")!)
    let resp = HTTPURLResponse(url: URL(string: "https://ref.sis.test/a")!,
                               statusCode: 302,
                               httpVersion: "HTTP/1.1",
                               headerFields: ["Location": "https://evil.mail.test/b"])!
    var got: URLRequest? = URLRequest(url: URL(string: "https://x.test")!)
    var called = false
    c.urlSession(s, task: task, willPerformHTTPRedirection: resp, newRequest: URLRequest(url: URL(string: "https://evil.mail.test/b")!)) { r in
      called = true
      got = r
    }
    XCTAssertTrue(called)
    XCTAssertNil(got)
    s.invalidateAndCancel()
  }

  func testEmptyTokenIsSkipped() {
    let p = item(token: "")
    XCTAssertNil(PushDelivery.request(userInfo: push, now: now, item: p))
  }

}

// MARK: - URLSessionConfiguration stub

extension URLSessionConfiguration {
  /// After the swap in PushDeliveryTests.stub(_:), this calls the real `ephemeral` and routes the session through StubProtocol only. `dynamic` keeps the inner call going through the Objective-C runtime, so it reaches the swapped (real) method instead of recursing.
  @objc dynamic class func sis_stubbedEphemeral() -> URLSessionConfiguration {
    let c = sis_stubbedEphemeral()
    c.protocolClasses = [PushDeliveryTests.StubProtocol.self]
    return c
  }
}

/// The stored list as the app writes it: a JSON array text.
private func listText(_ ids: [String]) -> String {
    String(data: try! JSONEncoder().encode(ids), encoding: .utf8)!
}

/// Contract (red until built): the list is the app group value sis.private_chats, a JSON array string.
class PrivateChatsTests: XCTestCase {
    
    // 1:1 true
    func testIsPrivateListedOneToOne() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: false, stored: "[\"c1\"]"))
    }
    
    // listed group true
    func testIsPrivateListedGroup() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: true, stored: "[\"c1\"]"))
    }
    
    // "not json" 1:1 true
    func testIsPrivateNotJsonOneToOne() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: false, stored: "not json"))
    }
    
    // "{}" 1:1 true
    func testIsPrivateEmptyJsonObjectOneToOne() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: false, stored: "{}"))
    }
    
    // stored 7, 1:1 true
    func testIsPrivateStoredSevenOneToOne() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: false, stored: 7))
    }
    
    // "not json" group true: the push itself says what is a group, so it is not trusted here
    func testIsPrivateNotJsonGroup() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: true, stored: "not json"))
    }
    
    // control stored "[\"other\"]" 1:1 false
    func testIsPrivateControlStoredFalse() {
        XCTAssertFalse(PrivateChats.isPrivate(chat: "c1", group: false, stored: "[\"other\"]"))
    }
    
    // control "[]" 1:1 false
    func testIsPrivateEmptyArrayFalse() {
        XCTAssertFalse(PrivateChats.isPrivate(chat: "c1", group: false, stored: "[]"))
    }
    
    // category "SIS_MESSAGE" listed -> "SIS_MESSAGE_LOCKED"
    func testCategoryLockedWhenListed() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: false, stored: "[\"c1\"]"), "SIS_MESSAGE_LOCKED")
    }
    
    // category "SIS_MESSAGE" unlisted stays
    func testCategoryUnlistedStays() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: false, stored: "[]"), "SIS_MESSAGE")
    }
    
    // category "SIS_MESSAGE_LOCKED" unlisted stays "SIS_MESSAGE_LOCKED"
    func testCategoryLockedUnlistedStaysLocked() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE_LOCKED", chat: "c1", group: false, stored: "[]"), "SIS_MESSAGE_LOCKED")
    }

    func testIsPrivateMissingListOneToOne() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: false, stored: nil))
    }

    func testIsPrivateMissingListGroup() {
        XCTAssertTrue(PrivateChats.isPrivate(chat: "c1", group: true, stored: nil))
    }

    func testCategoryMissingListOneToOne() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: false, stored: nil), "SIS_MESSAGE_LOCKED")
    }

    func testCategoryMissingListGroup() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: true, stored: nil), "SIS_MESSAGE_LOCKED")
    }

    func testCategoryIncompleteOrUnreadableLocksBoth() {
        for stored in [listText(["*", "other"]), "not json", "{}"] {
            for group in [false, true] {
                XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: group, stored: stored), "SIS_MESSAGE_LOCKED", stored)
            }
        }
    }

    func testCategoryFullListGroupStays() {
        XCTAssertEqual(PrivateChats.category("SIS_MESSAGE", chat: "c1", group: true, stored: listText(["other"])), "SIS_MESSAGE")
    }
}

/// A list the notification code begins is incomplete: the mark comes first. nil = no change.
class PrivateChatsAddingTests: XCTestCase {
    private func added(_ chat: String, _ stored: Any?) throws -> [String] {
        let text = try XCTUnwrap(PrivateChats.adding(chat: chat, opened: true, stored: stored))
        return try JSONDecoder().decode([String].self, from: Data(text.utf8))
    }

    func testMissingListBeginsIncomplete() throws {
        XCTAssertEqual(try added("c1", nil), ["*", "c1"])
    }

    func testSecondIdKeepsTheMark() throws {
        XCTAssertEqual(try added("c2", listText(["*", "c1"])), ["*", "c1", "c2"])
    }

    func testOrdinaryAddHasNoMark() throws {
        XCTAssertEqual(try added("c2", listText(["c1"])), ["c1", "c2"])
        XCTAssertEqual(try added("c1", listText([])), ["c1"])
    }

    func testNotOpenedChangesNothing() {
        XCTAssertNil(PrivateChats.adding(chat: "c2", opened: false, stored: nil))
        XCTAssertNil(PrivateChats.adding(chat: "c2", opened: false, stored: listText(["c1"])))
    }

    func testAlreadyListedChangesNothing() {
        XCTAssertNil(PrivateChats.adding(chat: "c1", opened: true, stored: listText(["c1"])))
        XCTAssertNil(PrivateChats.adding(chat: "c1", opened: true, stored: listText(["*", "c1"])))
    }

    func testUnreadableListChangesNothing() {
        XCTAssertNil(PrivateChats.adding(chat: "c1", opened: true, stored: "not json"))
        XCTAssertNil(PrivateChats.adding(chat: "c1", opened: true, stored: "{}"))
        XCTAssertNil(PrivateChats.adding(chat: "c1", opened: true, stored: 7))
    }

    func testIncompleteListAtTheTap() {
        let stored = listText(["*", "other"])
        XCTAssertFalse(PrivateChats.refuses(chat: "c1", group: false, stored: stored))
        XCTAssertTrue(PrivateChats.refuses(chat: "other", group: false, stored: stored))
        XCTAssertFalse(PrivateChats.refuses(chat: "*", group: false, stored: stored))
    }
}

/// A reply typed in a notification already on screen, when its chat is private: never sent, one line says so.
class RefusedReplyTests: XCTestCase {
    private func refused(_ stored: Any?, group: Bool = false, text: String = "on my way", turkish: Bool = false) -> (remove: [String], post: String?)? {
        NotificationActionResult.refusedReply(chat: "c1", group: group, stored: stored, text: text, turkish: turkish)
    }

    func testListedEnglish() {
        XCTAssertEqual(refused("[\"c1\"]")?.post, "Not sent: on my way")
    }

    func testListedTurkish() {
        XCTAssertEqual(refused("[\"c1\"]", turkish: true)?.post, "Gönderilemedi: on my way")
    }

    func testListedGroup() {
        XCTAssertEqual(refused("[\"c1\"]", group: true)?.post, "Not sent: on my way")
    }

    func testNotListedGoesOn() {
        XCTAssertNil(refused("[\"other\"]"))
    }

    func testEmptyListGoesOn() {
        XCTAssertNil(refused("[]"))
    }

    func testUnreadableOneToOne() {
        XCTAssertEqual(refused("not json")?.post, "Not sent: on my way")
    }

    func testUnreadableGroupGoesOn() {
        XCTAssertNil(refused("not json", group: true))
    }

    /// Notifications already on screen stay as today.
    func testMissingListGoesOn() {
        XCTAssertNil(refused(nil))
    }

    func testTextIsTrimmed() {
        XCTAssertEqual(refused("[\"c1\"]", text: "  hi \n")?.post, "Not sent: hi")
    }

    func testEmptyTextShowsNoBareLine() {
        for text in ["", "  \n "] {
            for turkish in [false, true] {
                let r = refused("[\"c1\"]", text: text, turkish: turkish)
                XCTAssertNotNil(r?.remove, "still refused")
                XCTAssertNil(r?.post, "no bare line")
            }
        }
    }
}

final class PrivateChatsHelperTests: XCTestCase {
  func testAnswerNothingStored() {
    let result = PrivateChats.answer(nil)
    XCTAssertNil(result)
  }

  func testAnswerTextIsUnchanged() {
    let stored = "[\"c1\"]"
    let result = PrivateChats.answer(stored)
    XCTAssertEqual(result, stored)
  }

  func testAnswerNotTextIsEmpty() {
    let resultInt = PrivateChats.answer(7)
    XCTAssertEqual(resultInt, "")
    let resultArray = PrivateChats.answer(["c1"])
    XCTAssertEqual(resultArray, "")
  }

  func testOpenedReactionOtherText() {
    let body = "Reacted 👍 to: \"hi\""
    let generic = "New reaction"
    let result = PrivateChats.openedReaction(body: body, generic: generic)
    XCTAssertTrue(result)
  }

  func testGenericWordsAreNotOpened() {
    let body = "New reaction"
    let generic = "New reaction"
    let result = PrivateChats.openedReaction(body: body, generic: generic)
    XCTAssertFalse(result)
  }
}
