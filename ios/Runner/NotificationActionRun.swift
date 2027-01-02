import UIKit

/// Background time for a notification action, behind a seam so tests can make time run out.
protocol BackgroundTime {
  func begin(expired: @escaping () -> Void) -> UIBackgroundTaskIdentifier
  func end(_ id: UIBackgroundTaskIdentifier)
}

struct ApplicationBackgroundTime: BackgroundTime {
  func begin(expired: @escaping () -> Void) -> UIBackgroundTaskIdentifier {
    UIApplication.shared.beginBackgroundTask(expirationHandler: expired)
  }

  func end(_ id: UIBackgroundTaskIdentifier) {
    UIApplication.shared.endBackgroundTask(id)
  }
}

enum NotificationActionRun {
  /// `completion` and `time.end` each run exactly once: when the work reports (ok or failed) or when time expires, whichever comes first. The expiry handler (main thread) and the URLSession callback (another queue) can race, so a lock guards the once-flag.
  static func run(time: BackgroundTime, work: (@escaping (Bool) -> Void) -> Void, completion: @escaping () -> Void) {
    let lock = NSLock()
    var finished = false
    var task: UIBackgroundTaskIdentifier = .invalid

    func finishOnce() {
      lock.lock()
      let first = !finished
      finished = true
      let id = task
      lock.unlock()
      guard first else { return }
      completion()
      if id != .invalid { time.end(id) }
    }

    let id = time.begin(expired: { finishOnce() })
    lock.lock()
    task = id
    let already = finished
    lock.unlock()
    // Expiry fired before the id was stored: finishOnce could not end it.
    if already && id != .invalid { time.end(id) }
    work { _ in finishOnce() }
  }
}

/// What to do once notification-action answered: which delivered notifications to take away (only those
/// that were there at the tap) and which line to post, if any.
enum NotificationActionResult {
  static func after(ok: Bool, reply: String?, idsAtTap: [String], turkish: Bool) -> (remove: [String], post: String?) {
    if ok { return (idsAtTap, nil) }
    if let reply = reply { return ([], (turkish ? "Gönderilemedi: " : "Not sent: ") + reply) }
    return ([], turkish ? "Okundu olarak işaretlenemedi" : "Not marked as read")
  }

  /// A tap on Reply for a private chat: never posted, nothing kept; `post` is the line to show. Nil: not private, go on as before.
  static func refusedReply(chat: String, group: Bool, stored: Any?, text: String, turkish: Bool) -> (remove: [String], post: String?)? {
    // A notification already on screen: a missing list changes nothing.
    guard stored != nil, PrivateChats.isPrivate(chat: chat, group: group, stored: stored) else { return nil }
    let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // Empty or too long: refused all the same, with no line.
    if reply.isEmpty || reply.utf16.count > 4000 { return ([], nil) }
    return after(ok: false, reply: reply, idsAtTap: [], turkish: turkish)
  }
}
