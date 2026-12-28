package com.esd.sis

import java.net.URLEncoder
import org.json.JSONArray
import org.json.JSONObject

/**
 * Kotlin twin of notification_inbox.dart (addToInbox, inboxSummary). Works on the text the Dart side
 * keeps in shared preferences: a JSON array of chats, oldest-updated first, each
 * {"c": id, "t": title, "g": group, "l": [{"s": sender, "x": text, "a": atMillis, "m": messageId?, "u": senderId?}],
 * "n": count, "p": posted}. The native receiver stores a push here so that a chat's notification
 * keeps every unread line even while the Dart handler is still deferred.
 */
object PushInbox {
    const val MAX_LINES = 25
    private val UUID_SHAPE = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

    /** Chats parsed from [raw]; empty on null or unreadable text. */
    fun parse(raw: String?): JSONArray {
        if (raw == null) return JSONArray()
        return try {
            JSONArray(raw)
        } catch (e: Exception) {
            JSONArray()
        }
    }

    /**
     * [raw] with one more message for [conversationId], as JSON text. A separate [sender] and
     * [chat] (a group message) win over the title; else "Sender @ Group" is a group, else a 1:1.
     * A line whose [messageId] is already stored is not added twice.
     * A [messageId] starting with "r:" is a reaction line: it replaces a stored line with the same id and does not raise the count.
     */
    fun add(
        raw: String?,
        conversationId: String,
        title: String,
        sender: String?,
        chat: String?,
        text: String,
        at: Long,
        messageId: String?,
        senderId: String? = null,
    ): String {
        val chats = parse(raw)
        val existing = find(chats, conversationId)
        val old = existing?.getJSONArray("l") ?: JSONArray()
        // shortcut: a reaction line does not raise the unread count (the "N new messages" text counts messages only); upgrade if reactions should count.
        val reaction = messageId != null && messageId.startsWith("r:")
        if (messageId != null && !reaction && (0 until old.length()).any { old.getJSONObject(it).optString("m") == messageId }) {
            return chats.toString()
        }

        val at3 = title.indexOf(" @ ")
        val group = sender != null && chat != null || at3 >= 0
        val lineSender = when {
            sender != null && chat != null -> sender
            at3 >= 0 -> title.substring(0, at3)
            else -> title
        }
        val chatTitle = when {
            sender != null && chat != null -> chat
            at3 >= 0 -> title.substring(at3 + 3)
            else -> title
        }

        val line = JSONObject().put("s", lineSender).put("x", text).put("a", at)
        if (messageId != null) line.put("m", messageId)
        if (senderId != null && UUID_SHAPE.matches(senderId)) line.put("u", senderId)
        val all = (0 until old.length()).map { old.getJSONObject(it) }.filter { !reaction || it.optString("m") != messageId } + line
        val lines = JSONArray(all.takeLast(MAX_LINES))

        val updated = JSONObject()
            .put("c", conversationId)
            .put("t", chatTitle)
            .put("g", group)
            .put("l", lines)
            .put("n", (existing?.optInt("n", 0) ?: 0) + (if (reaction) 0 else 1))
            .put("p", existing?.optInt("p", 0) ?: 0)

        val result = JSONArray()
        for (i in 0 until chats.length()) {
            if (chats.getJSONObject(i).optString("c") != conversationId) result.put(chats.getJSONObject(i))
        }
        return result.put(updated).toString()
    }

    /** The chat object for [conversationId] in [chats], or null. */
    fun find(chats: JSONArray, conversationId: String): JSONObject? {
        for (i in 0 until chats.length()) {
            val c = chats.getJSONObject(i)
            if (c.optString("c") == conversationId) return c
        }
        return null
    }

    /** [raw] without the chat [conversationId], as JSON text (twin of Dart's removeFromInbox); other chats keep their order. */
    fun remove(raw: String?, conversationId: String): String {
        val chats = parse(raw)
        val result = JSONArray()
        for (i in 0 until chats.length()) {
            if (chats.getJSONObject(i).optString("c") != conversationId) result.put(chats.getJSONObject(i))
        }
        return result.toString()
    }

    /** When the newest message of one chat was sent: what its notification shows as its time. */
    fun newestAt(chat: JSONObject): Long {
        val lines = chat.getJSONArray("l")
        return (0 until lines.length()).maxOfOrNull { lines.getJSONObject(it).optLong("a") } ?: 0L
    }

    /** What tells two lines apart: a replaced reaction keeps its "m" with a new "a", and old pushes have no "m". */
    fun lineKey(line: JSONObject): String = line.optString("m") + "|" + line.optLong("a")

    /** [raw] without the lines [seen] (by [lineKey]) of chat [conversationId], as JSON text; the chat goes when no line is left, and "n" counts what stays. */
    fun removeLines(raw: String?, conversationId: String, seen: Set<String>): String {
        val chats = parse(raw)
        val chat = find(chats, conversationId) ?: return chats.toString()
        val lines = chat.getJSONArray("l")
        val left = (0 until lines.length()).map { lines.getJSONObject(it) }.filter { lineKey(it) !in seen }
        if (left.isEmpty()) return remove(raw, conversationId)
        val count = left.count { !it.optString("m").startsWith("r:") }
        chat.put("l", JSONArray(left)).put("n", count).put("p", minOf(chat.optInt("p", 0), count))
        return chats.toString()
    }

    /** [raw] with the picture file name [file] stored on the line of [messageId] in chat [conversationId] (key "i"), as JSON text; null when that line is not there (the member already read the chat), so a late picture never brings a cleared chat back. */
    fun setImage(raw: String?, conversationId: String, messageId: String, file: String): String? {
        val chats = parse(raw)
        val lines = find(chats, conversationId)?.getJSONArray("l") ?: return null
        for (i in 0 until lines.length()) {
            val line = lines.getJSONObject(i)
            if (line.optString("m") == messageId) {
                line.put("i", file)
                return chats.toString()
            }
        }
        return null
    }

    /** Every picture file name ("i") any stored line of [raw] still points at. */
    fun images(raw: String?): Set<String> {
        val chats = parse(raw)
        val names = mutableSetOf<String>()
        for (c in 0 until chats.length()) {
            val lines = chats.getJSONObject(c).getJSONArray("l")
            for (i in 0 until lines.length()) {
                val name = lines.getJSONObject(i).optString("i")
                if (name.isNotEmpty()) names.add(name)
            }
        }
        return names
    }

    /** '1 new message' / 'N new messages', or 'N new messages from K chats' for several chats; '' when empty. The three texts come from the caller's string resources (defaults are English); [many] takes the count as %1$d, [fromChats] takes the count as %1$d and the chat count as %2$d. */
    fun summary(
        chats: JSONArray,
        one: String = "1 new message",
        many: String = "%1\$d new messages",
        fromChats: String = "%1\$d new messages from %2\$d chats",
    ): String {
        if (chats.length() == 0) return ""
        var total = 0
        for (i in 0 until chats.length()) total += chats.getJSONObject(i).optInt("n", 0)
        if (total == 0) return ""
        return when {
            chats.length() > 1 -> fromChats.format(total, chats.length())
            total == 1 -> one
            else -> many.format(total)
        }
    }

    /**
     * The storage path of the picture of chat [conversationId] in the chat list snapshot text
     * [snapshot] ({"v":1,"owner":id,"list":[{"id":..,"title":String?,"avatarPath":String?,"other":{"avatar":String?}?}]}):
     * a group (non-null "title") uses its own "avatarPath", a 1:1 uses "other"."avatar".
     * Null when the snapshot is missing, unreadable, belongs to another [owner], or has no picture.
     */
    fun avatarPath(snapshot: String?, owner: String, conversationId: String): String? {
        if (snapshot == null) return null
        return try {
            val root = JSONObject(snapshot)
            if (root.optString("owner") != owner) return null
            val list = root.getJSONArray("list")
            for (i in 0 until list.length()) {
                val c = list.getJSONObject(i)
                if (c.optString("id") != conversationId) continue
                val path = if (!c.isNull("title")) {
                    c.optString("avatarPath", "")
                } else {
                    c.optJSONObject("other")?.optString("avatar", "") ?: ""
                }
                return if (path.isEmpty() || path == "null") null else path
            }
            null
        } catch (e: Exception) {
            null
        }
    }

    /** The time of the newest message of [conversationId] the chat list snapshot says is read ("readAt", written by PushFeedWriter); null when it does not say or is later than now. */
    fun readUpTo(snapshot: String?, owner: String, conversationId: String): Long? {
        if (snapshot == null) return null
        return try {
            val root = JSONObject(snapshot)
            if (root.optString("owner") != owner) return null
            val list = root.getJSONArray("list")
            val chat = (0 until list.length()).map { list.getJSONObject(it) }.firstOrNull { it.optString("id") == conversationId }
            chat?.optLong("readAt", 0L)?.takeIf { it > 0 && it <= System.currentTimeMillis() }
        } catch (e: Exception) {
            null
        }
    }

    /** The file name Dart's Uri.encodeComponent gives a storage path in the attachment cache. */
    fun cacheFileName(path: String): String =
        URLEncoder.encode(path, "UTF-8").replace("+", "%20").replace("%21", "!").replace("%7E", "~").replace("%27", "'").replace("%28", "(").replace("%29", ")")
}
