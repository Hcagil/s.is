import Foundation

/// The private chats of this phone, ids only: a JSON array string in the app group. The app and the notification extension add; only sign-out or another member wipes.
enum PrivateChats {
  static let key = "sis.private_chats"
  private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.esd.sis") }

  /// In a list a notification created while there was none: incomplete, not a chat id. The app's write drops it.
  private static let incomplete = "*"

  static func stored() -> Any? { defaults?.object(forKey: key) }

  private static func ids(_ stored: Any?) -> [String]? {
    guard let s = stored as? String, let data = s.data(using: .utf8) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? [String]
  }

  /// The new list once `chat` had a locked text really opened; nil: no change (also an unreadable list).
  static func adding(chat: String, opened: Bool, stored: Any?) -> String? {
    let known = ids(stored)
    if !opened || (stored != nil && known == nil) || known?.contains(chat) == true { return nil }
    guard let data = try? JSONSerialization.data(withJSONObject: (known ?? [incomplete]) + [chat]) else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func save(_ list: String) { defaults?.set(list, forKey: key) }

  /// A tap on a notification already drawn: only the ids count; a missing or incomplete list changes nothing.
  static func refuses(chat: String, group: Bool, stored: Any?) -> Bool {
    if stored == nil { return false }
    guard let list = ids(stored) else { return !group }
    return chat != incomplete && list.contains(chat)
  }

  /// At draw time. Missing, incomplete or unreadable list: private for a one-to-one chat.
  static func isPrivate(chat: String, group: Bool, stored: Any?) -> Bool {
    guard let list = ids(stored) else { return !group }
    return list.contains(chat) || (!group && list.contains(incomplete))
  }

  static func category(_ current: String, chat: String, group: Bool, stored: Any?) -> String {
    current == "SIS_MESSAGE" && isPrivate(chat: chat, group: group, stored: stored) ? "SIS_MESSAGE_LOCKED" : current
  }

  /// The extension leaves an unreadable list alone (overwriting it would open every other one-to-one chat); the app rewrites it.
  static func add(_ chats: [String], heal: Bool) {
    let old = stored()
    let known = ids(old)
    if old != nil && known == nil && !heal { return }
    var list = (known ?? []).filter { $0 != incomplete }
    for chat in chats where !list.contains(chat) { list.append(chat) }
    guard let data = try? JSONSerialization.data(withJSONObject: list), let s = String(data: data, encoding: .utf8) else { return }
    defaults?.set(s, forKey: key)
  }

  static func wipe() { defaults?.removeObject(forKey: key) }
}
