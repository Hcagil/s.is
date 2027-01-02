import UIKit
import UserNotifications

/// Adds the small picture of a photo or video message to its notification (see NotificationPicture.kt for the Android twin). Runs inside the system's 30 s budget; the download gives up after 10 s so the text always arrives.
final class NotificationService: UNNotificationServiceExtension, URLSessionDownloadDelegate {
  private let lock = NSLock()
  private var handler: ((UNNotificationContent) -> Void)?
  private var content: UNMutableNotificationContent?
  private var task: URLSessionDownloadTask?
  private var video = false
  // A locked message: only its opened content has the key of its picture.
  private var locked = false
  private var lockedContent: String?
  private var messageId = ""
  private let caller = URLSessionDeliveryCaller()
  private var pending = 2 // picture part and delivery call; guarded by lock

  override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
    guard let mutable = request.content.mutableCopy() as? UNMutableNotificationContent else {
      contentHandler(request.content)
      return
    }
    lock.lock(); handler = contentHandler; content = mutable; lock.unlock()
    if let reaction = PushPeek.reactionContent(for: mutable.userInfo) {
      // A reaction push (kind "reaction"): text built on this phone; see PushPeek.reactionContent.
      if let title = reaction.title { mutable.title = title }
      mutable.body = reaction.body
      // Not the generic words: really opened, so the chat is private from now on, as on Android.
      let generic = PeekCore.reactionText(emoji: nil, quote: nil, quoteKind: nil, turkish: Locale.preferredLanguages.first?.hasPrefix("tr") ?? false)
      if PrivateChats.openedReaction(body: reaction.body, generic: generic), let chat = mutable.userInfo["conversation_id"] as? String, let list = PrivateChats.adding(chat: chat, opened: (mutable.userInfo["encrypted"] as? String) == "true", stored: PrivateChats.stored()) {
        PrivateChats.save(list)
      }
    } else {
    // An encrypted chat's push: the real text from this phone's own store when it can be read (PushPeek.swift), else the locked text the server sent.
    // A plain push with the real text is saved too (PushPeek.savePlain), so the app has it when it opens; the notification itself is unchanged.
    PushPeek.savePlain(for: mutable.userInfo)
    let peek = PushPeek.peek(for: mutable.userInfo)
    lockedContent = peek.content
    // The name comes from this phone's own copy of the chat when it has one, not from the push.
    if let name = peek.name { mutable.title = name }
    if let text = peek.text {
      mutable.body = PushPeek.shownBody(text: text, sender: peek.name ?? (mutable.userInfo["sender"] as? String))
      // Really opened: private from now on, also with the app closed, whatever the push says about a group.
      if let chat = mutable.userInfo["conversation_id"] as? String, let list = PrivateChats.adding(chat: chat, opened: (mutable.userInfo["encrypted"] as? String) == "true", stored: PrivateChats.stored()) {
        PrivateChats.save(list)
      }
    } else if (mutable.userInfo["encrypted"] as? String) == "true" {
      // The one fallback text, the same words as Android's notification_fallback string (res/values/strings.xml, values-tr).
      let turkish = Locale.preferredLanguages.first?.hasPrefix("tr") ?? false
      mutable.body = turkish ? "Yeni mesaj" : "New message"
    }
    }
    // A listed chat gets the private Reply, whatever the push says.
    if let chat = mutable.userInfo["conversation_id"] as? String {
      mutable.categoryIdentifier = PrivateChats.category(mutable.categoryIdentifier, chat: chat, group: mutable.userInfo["chat"] != nil, stored: PrivateChats.stored())
    }
    // Marks the message delivered for the sender, before the content goes out; skips and errors just end it.
    PushDelivery.run(userInfo: mutable.userInfo, reader: KeychainDeliveryReader(), caller: caller) { [weak self] in self?.partDone() }
    // Only our own Supabase host: the push's action link is built from the same SUPABASE_URL as the picture link.
    guard let link = mutable.userInfo["thumb_url"] as? String, let url = URL(string: link), url.scheme == "https", let actionLink = mutable.userInfo["action_url"] as? String, let actionHost = URL(string: actionLink)?.host, let host = url.host, host.lowercased() == actionHost.lowercased() else {
      partDone()
      return
    }
    video = (mutable.userInfo["thumb_kind"] as? String) == "video"
    locked = (mutable.userInfo["encrypted"] as? String) == "true"
    messageId = (mutable.userInfo["message_id"] as? String) ?? ""
    if locked && lockedContent == nil {
      partDone()
      return
    }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 10
    // The link is a short-lived signed link: it is never logged.
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    let task = session.downloadTask(with: url)
    self.task = task
    task.resume()
  }

  override func serviceExtensionTimeWillExpire() {
    task?.cancel()
    caller.cancel()
    finish()
  }

  private func partDone() {
    lock.lock()
    pending -= 1
    let ready = pending <= 0
    lock.unlock()
    if ready { finish() }
  }

  /// Hands the content (with the picture when there is one) to the system, once.
  private func finish() {
    lock.lock()
    let h = handler, c = content
    handler = nil
    lock.unlock()
    if let h = h, let c = c { h(c) }
  }

  /// [image] with a round dark badge and a white play triangle in the middle (the video's poster).
  static func withPlayMark(_ image: UIImage) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = image.scale
    return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
      image.draw(at: .zero)
      let cx = image.size.width / 2
      let cy = image.size.height / 2
      let d = min(image.size.width, image.size.height) * 0.28
      UIColor(white: 0, alpha: 0.6).setFill()
      UIBezierPath(ovalIn: CGRect(x: cx - d / 2, y: cy - d / 2, width: d, height: d)).fill()
      let t = d * 0.22
      let triangle = UIBezierPath()
      triangle.move(to: CGPoint(x: cx - t * 0.6, y: cy - t))
      triangle.addLine(to: CGPoint(x: cx - t * 0.6, y: cy + t))
      triangle.addLine(to: CGPoint(x: cx + t * 1.1, y: cy))
      triangle.close()
      UIColor.white.setFill()
      triangle.fill()
    }
  }

  // A redirect is never followed: the signed link answers directly.
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  // Stops the download as soon as it passes 256 KiB, not after it is all on disk.
  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    if totalBytesWritten > 262_144 {
      downloadTask.cancel()
    }
  }

  func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    guard let response = downloadTask.response as? HTTPURLResponse,
          response.statusCode == 200,
          var data = try? Data(contentsOf: location),
          data.count <= 262_144 else { return }
    if locked {
      // Locked bytes: opened in memory, the file on disk stays as it came and goes with this call. When they do not open, the notification has its words and no picture.
      guard let content = lockedContent, let opened = RustPeekDecryptor.picture(content: content, messageId: messageId, sealed: data) else { return }
      data = opened.picture
      video = opened.video
    }
    guard let image = UIImage(data: data) else { return }
    let shown = video ? NotificationService.withPlayMark(image) : image
    guard let jpeg = shown.jpegData(compressionQuality: 0.85) else { return }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
    guard (try? jpeg.write(to: file)) != nil,
          let attachment = try? UNNotificationAttachment(identifier: "picture", url: file, options: [UNNotificationAttachmentOptionsTypeHintKey: "public.jpeg"]) else { return }
    lock.lock(); content?.attachments = [attachment]; lock.unlock()
  }

  // Picture part over: success, failure or cancel.
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    partDone()
  }
}
