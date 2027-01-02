package com.esd.sis

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import androidx.core.graphics.drawable.IconCompat
import java.io.File
import org.json.JSONObject

object InstantPush {
    const val GROUP = "sis.messages"
    private val LEGACY_CHANNELS = listOf("sis-instant", "sis-instant-sound", "sis-instant-vibrate", "sis-instant-quiet")
    const val CHANNEL_SUMMARY = "summary"
    const val SUMMARY_ID = 0

    private const val ENQUEUE_GAP_MS = 300L
    private const val QUIET_MS = 8000L
    private const val PICTURE_OPEN_BY_MS = 4000L
    private val UUID_SHAPE = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

    // Per process, as Dart kept them per isolate: when this process last posted, and when its last draw ended.
    private var lastPostAt = 0L
    private var lastDrawEnd = 0L
    @Volatile private var legacyChannelsDeleted = false

    // One draw or picture update of the stored inbox at a time: the late picture (another thread) must not interleave with a newer push's read-modify-write.
    private val drawLock = Any()

    /** Runs [block] with no draw in between: for a read-modify-write of the inbox and its notification. */
    fun <T> exclusive(block: () -> T): T = synchronized(drawLock) { block() }

    // Real text of peeked encrypted lines by message id: memory only, never the inbox or SharedPreferences; a restarted process shows those lines locked. Guarded by drawLock.
    private val peekedTexts = object : LinkedHashMap<String, String>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?): Boolean = size > 50
    }

    /** What one notification does once the chat's choices met the defaults (Dart's EffectiveAlert). [tone] null is the system default and is always null when [sound] is off. */
    data class Alert(val sound: Boolean, val tone: String?, val vibration: Boolean)

    /** Dart's resolveAlert: the chat's own choice over the defaults JSON ({"s","t","v"}), read from the same preferences. */
    fun effectiveAlert(defaultsJson: String?, chatsJson: String?, conversationId: String): Alert {
        val sound = alerts(defaultsJson, chatsJson, conversationId)
        val tone = if (!sound) {
            null
        } else {
            try {
                JSONObject(defaultsJson ?: "{}").let { if (it.isNull("t")) null else it.getString("t") }
            } catch (e: Exception) {
                null
            }
        }
        return Alert(sound, tone, vibrates(defaultsJson, chatsJson, conversationId))
    }

    /** The server's resolved choice for this push ("1" on, "0" off) over the stored one; null or anything else keeps the stored value. The tone is dropped when sound ends up off. */
    fun withPushAlert(a: Alert, pushSound: String?, pushVibration: String?): Alert {
        val sound = when (pushSound) { "1" -> true; "0" -> false; else -> a.sound }
        val vibration = when (pushVibration) { "1" -> true; "0" -> false; else -> a.vibration }
        return Alert(sound, if (sound) a.tone else null, vibration)
    }

    /** Dart's FNV-1a over UTF-16 units as lower-case hex, so a custom tone maps to the channel id Dart always used. */
    private fun fnv1a(s: String): String {
        var h = 0x811c9dc5L
        for (unit in s) {
            h = ((h xor unit.code.toLong()) * 0x01000193L) and 0xffffffffL
        }
        return h.toString(16)
    }

    /** Dart's alertChannelId, e.g. msg-sys-v1, msg-off-v0, msg-1a2b3c4d-v1. */
    fun alertChannelId(a: Alert): String {
        val tone = when {
            !a.sound -> "off"
            a.tone == null -> "sys"
            else -> fnv1a(a.tone)
        }
        return "msg-$tone-v${if (a.vibration) 1 else 0}"
    }

    /** The summary line in the phone's language; getText keeps the %1$d / %2$d markers for PushInbox.summary to fill. */
    fun summaryText(context: Context, chats: org.json.JSONArray): String =
        PushInbox.summary(
            chats,
            context.getString(R.string.summary_one),
            context.resources.getText(R.string.summary_many).toString(),
            context.resources.getText(R.string.summary_chats).toString(),
        )
    /** The channel's name in the phone's settings. */
    fun alertChannelName(
        a: Alert,
        messages: String = "Messages",
        customTone: String = "Messages (custom tone)",
        silent: String = "Messages (silent)",
        noVibration: String = ", no vibration",
    ): String =
        (if (a.sound) (if (a.tone == null) messages else customTone) else silent) + (if (a.vibration) "" else noVibration)

    /** Creates the channel for [a] if it does not exist (an existing one, with the member's own settings, is left alone) and returns its id. Same settings the notifications plugin gave it: high importance, the tone or the default notification sound, notification audio usage. */
    fun ensureAlertChannel(context: Context, a: Alert): String {
        val id = alertChannelId(a)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(id, alertChannelName(a, context.getString(R.string.channel_messages), context.getString(R.string.channel_custom_tone), context.getString(R.string.channel_silent), context.getString(R.string.channel_no_vibration)), NotificationManager.IMPORTANCE_HIGH)
            channel.description = context.getString(R.string.channel_description)
            if (a.sound) {
                val uri = if (a.tone == null) RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION) else Uri.parse(a.tone)
                channel.setSound(uri, AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            } else {
                channel.setSound(null, null)
            }
            channel.enableVibration(a.vibration)
            (context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
        }
        return id
    }

    /** True when the shade has been quiet for [QUIET_MS], so this draw may make a sound; a burst alerts once. */
    @Synchronized
    fun isLoud(): Boolean = lastDrawEnd == 0L || System.currentTimeMillis() - lastDrawEnd > QUIET_MS

    @Synchronized
    private fun markDrawEnd() {
        lastDrawEnd = System.currentTimeMillis()
    }

    /** Waits only as long as it takes to leave [ENQUEUE_GAP_MS] since this process's last post (Android sheds an app's notifications past about 5 enqueues a second), then counts as a post itself. */
    @Synchronized
    private fun pace() {
        val wait = ENQUEUE_GAP_MS - (System.currentTimeMillis() - lastPostAt)
        if (lastPostAt != 0L && wait > 0) {
            try {
                Thread.sleep(wait)
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
            }
        }
        lastPostAt = System.currentTimeMillis()
    }

    /** For tests: forgets the pacing and quiet state of this process. */
    fun resetPacing() {
        lastPostAt = 0L
        lastDrawEnd = 0L
    }

    fun notificationId(conversationId: String): Int {
        var h = 0x811c9dc5L
        for (unit in conversationId) {
            h = ((h xor unit.code.toLong()) * 0x01000193L) and 0x7fffffffL
        }
        val result = h.toInt()
        return if (result == 0) 1 else result
    }

    /** Whether the native side draws this push now: high-priority pushes are drawn here too (the Dart handler no longer draws on Android). */
    fun shouldPostNow(hasNotificationBlock: Boolean, appInForeground: Boolean, owner: String?, targetUser: String?, notificationsEnabled: Boolean, hasFields: Boolean): Boolean {
        return !hasNotificationBlock && !appInForeground && owner != null && !targetUser.isNullOrBlank() && targetUser == owner && notificationsEnabled && hasFields
    }

    private fun resolve(defaultsJson: String?, chatsJson: String?, conversationId: String, key: String): Boolean {
        val defaults = try {
            JSONObject(defaultsJson ?: "{}")
        } catch (e: Exception) {
            JSONObject("{}")
        }

        val chat = try {
            JSONObject(chatsJson ?: "{}").optJSONObject(conversationId)
        } catch (e: Exception) {
            null
        }

        return when (chat?.optString(key, "byDefault")) {
            "on" -> true
            "off" -> false
            else -> defaults.optBoolean(key, true)
        }
    }

    /** Whether the chat's SOUND resolves on (Dart's resolveAlert). Name kept for the shared-vector test. */
    fun alerts(defaultsJson: String?, chatsJson: String?, conversationId: String): Boolean =
        resolve(defaultsJson, chatsJson, conversationId, "s")

    /** Whether the chat's VIBRATION resolves on (Dart's resolveAlert). */
    fun vibrates(defaultsJson: String?, chatsJson: String?, conversationId: String): Boolean =
        resolve(defaultsJson, chatsJson, conversationId, "v")


    /** The cached picture of the chat (1:1: the other person, group: its own), or null. Read from the
     * chat list snapshot (support dir) and the attachment cache (cache dir) the Dart side keeps. */
    private fun avatarFor(context: Context, owner: String, conversationId: String): Bitmap? = try {
        val snapshot = File(context.filesDir, "chat_list.json").takeIf { it.exists() }?.readText()
        val path = PushInbox.avatarPath(snapshot, owner, conversationId)
        val file = if (path == null) null else File(File(context.cacheDir, "attachments"), PushInbox.cacheFileName(path))
        if (file != null && file.exists()) BitmapFactory.decodeFile(file.path) else null
    } catch (e: Exception) {
        null
    }

    fun body(text: String, sender: String?, group: Boolean): String {
        return if (group && !sender.isNullOrEmpty()) "$sender: $text" else text
    }

    /** The text of a reaction notification, built on the phone in the phone's language: the emoji [emoji] with the [quote] of the reacted message (already cut by the server or by the peek) or, for a media message, its [quoteKind] ("photo", "video", "sticker", "voice", "file"); "to your message" when neither is known. The generic text when [emoji] is null or blank. */
    fun reactionText(context: Context, emoji: String?, quote: String?, quoteKind: String?): String {
        if (emoji.isNullOrBlank()) return context.getString(R.string.reaction_generic)
        if (!quote.isNullOrBlank()) return context.getString(R.string.reaction_to_quote, emoji, quote)
        val res = when (quoteKind) {
            "photo" -> R.string.reaction_to_photo
            "video" -> R.string.reaction_to_video
            "sticker" -> R.string.reaction_to_sticker
            "voice" -> R.string.reaction_to_voice
            "file" -> R.string.reaction_to_file
            else -> R.string.reaction_to_message
        }
        return context.getString(res, emoji)
    }

    /** The tap contract of flutter_local_notifications, so the app opens the chat as it does for the notification Dart draws. Null when the app has no launch intent. */
    fun tapIntent(context: Context, id: Int, conversationId: String): PendingIntent? {
        val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return null
        launch.action = "SELECT_NOTIFICATION"
        launch.putExtra("notificationId", id)
        launch.putExtra("payload", conversationId)
        return PendingIntent.getActivity(context, id, TapProof.stamp(context, launch), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    /** Whether the Reply button is drawn. API 31+ enforces unlock itself (setAuthenticationRequired); below that nothing can, so a phone with a secure lock gets no Reply at all (Mark as read stays). */
    fun replyOffered(sdk: Int, deviceSecure: Boolean): Boolean = sdk >= Build.VERSION_CODES.S || !deviceSecure

    /** The Reply button of a PRIVATE (encrypted) chat's notification. It opens EncryptedReplyActivity (PendingIntent.getActivity, explicit component, exported=false), which hands the typed text to the app in memory; nothing is encrypted or sent here. Mutable only because the system fills in the typed text. Same unlock rule as the plain Reply. Mark as read is added before it by the caller (addMarkAsRead). */
    fun addEncryptedReply(context: Context, builder: NotificationCompat.Builder, conversationId: String, userId: String, id: Int) {
        if (!replyOffered(Build.VERSION.SDK_INT, (context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isDeviceSecure)) return
        val open = Intent(context, EncryptedReplyActivity::class.java)
            .setData(Uri.parse("sis-action://encrypted-reply/" + conversationId))
            .putExtra(EncryptedReplyActivity.EXTRA_CONVERSATION, conversationId)
            .putExtra(EncryptedReplyActivity.EXTRA_USER, userId)
        val reply = PendingIntent.getActivity(context, id, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        builder.addAction(NotificationCompat.Action.Builder(0, context.getString(R.string.action_reply), reply).setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY).setShowsUserInterface(true).setAuthenticationRequired(true).addRemoteInput(androidx.core.app.RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).setLabel(context.getString(R.string.action_reply_hint)).build()).build())
    }

    /** Whether the push's action token allows the plain Reply. The token is `v1.<base64url JSON {u,c,d,a,e}>.<sig>`; the phone cannot check the signature (the server does), it only reads `a`. Anything unreadable means no (fail closed). */
    fun tokenAllowsReply(token: String): Boolean = try {
        val a = JSONObject(String(android.util.Base64.decode(token.split(".")[1], android.util.Base64.URL_SAFE or android.util.Base64.NO_PADDING or android.util.Base64.NO_WRAP))).getJSONArray("a")
        (0 until a.length()).any { a.optString(it) == "reply" }
    } catch (e: Exception) {
        false
    }

    /** The Mark as read button (plain and private chats alike): a broadcast to NotificationActionReceiver with the push's action token; no message text is involved. */
    fun addMarkAsRead(context: Context, builder: NotificationCompat.Builder, conversationId: String, id: Int, token: String, url: String) {
        val read = PendingIntent.getBroadcast(context, id, NotificationActionReceiver.intentFor(context, conversationId, token, url, false), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        builder.addAction(NotificationCompat.Action.Builder(0, context.getString(R.string.action_mark_read), read).setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ).setShowsUserInterface(false).build())
    }

    /** The two buttons (Mark as read, Reply with a text box) for a chat's notification. The request code is the notification id; the intents differ by data, so chats and buttons never share a PendingIntent. The reply one is mutable because the system fills in the typed text. */
    fun addActions(context: Context, builder: NotificationCompat.Builder, conversationId: String, id: Int, token: String, url: String, canReply: Boolean) {
        addMarkAsRead(context, builder, conversationId, id, token, url)
        if (!canReply) return
        // Reply needs an unlocked phone: enforced by the system from API 31; below that it is simply not offered on a phone with a secure lock.
        if (!replyOffered(Build.VERSION.SDK_INT, (context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isDeviceSecure)) return
        val reply = PendingIntent.getBroadcast(context, id, NotificationActionReceiver.intentFor(context, conversationId, token, url, true), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        builder.addAction(NotificationCompat.Action.Builder(0, context.getString(R.string.action_reply), reply).setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY).setShowsUserInterface(false).setAuthenticationRequired(true).addRemoteInput(androidx.core.app.RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).setLabel(context.getString(R.string.action_reply_hint)).build()).build())
    }

    /** One silent group summary over every waiting chat (the Dart side posts the same, id 0); removed when no chat is left. Keep in sync with Dart _showSummary in local_push_display.dart. */
    fun postSummary(context: Context, inboxChats: org.json.JSONArray) {
        if (inboxChats.length() == 0) {
            NotificationManagerCompat.from(context).cancel(SUMMARY_ID)
            return
        }
        val summary = NotificationCompat.Builder(context, CHANNEL_SUMMARY)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setColor(ContextCompat.getColor(context, R.color.notification_accent))
            .setContentTitle("SIS")
            .setWhen((0 until inboxChats.length()).maxOf { PushInbox.newestAt(inboxChats.getJSONObject(it)) })
            .setShowWhen(true)
            .setContentText(summaryText(context, inboxChats))
            .setStyle(
                NotificationCompat.InboxStyle().also { s ->
                    for (i in inboxChats.length() - 1 downTo 0) {
                        val c = inboxChats.getJSONObject(i)
                        val all = c.getJSONArray("l")
                        val last = all.getJSONObject(all.length() - 1)
                        val who = last.optString("s")
                        s.addLine(c.optString("t") + ": " + (if (c.optBoolean("g") && who.isNotEmpty()) "$who: " else "") + last.optString("x"))
                    }
                    s.setSummaryText(summaryText(context, inboxChats))
                },
            )
            .setGroup(GROUP)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setAutoCancel(true)
            .build()
        NotificationManagerCompat.from(context).notify(SUMMARY_ID, summary)
    }

    /** Whether this push carries a picture link worth fetching: an https link and the message id its file is named after. */
    fun wantsPicture(extras: Bundle): Boolean =
        extras.getString("thumb_url")?.startsWith("https://") == true && !extras.getString("message_id").isNullOrEmpty()

    /** Runs after the text notification is already in the shade (the picture never delays it): fetches the small picture, stores its file name on the message's inbox line, and draws the chat's notification again, silently, with the picture. Does nothing when the picture cannot be fetched, the member has read the chat meanwhile (no inbox line any more) or the app came to the front. Blocks (network): call it off the main thread. */
    fun attachPicture(context: Context, extras: Bundle) {
        try {
            val url = extras.getString("thumb_url") ?: return
            val messageId = extras.getString("message_id") ?: return
            val conversationId = extras.getString("conversation_id") ?: return
            // Only for a signed-in member, and only from the host the push's own action link names (our Supabase host).
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val owner = prefs.getString("flutter.sis.push_inbox_owner", null) ?: return
            val actionHost = try { java.net.URI(extras.getString("action_url") ?: return).host } catch (e: Exception) { null }
            val thumbHost = try { java.net.URI(url).host } catch (e: Exception) { null }
            if (actionHost == null || thumbHost == null || !actionHost.equals(thumbHost, ignoreCase = true)) return
            // A locked message: only its peek has the key of the picture (none: nothing is fetched). The receiver has about 10 s, so after a slow download the picture is not opened any more.
            val locked = extras.getString("encrypted") == "true"
            val picture = if (locked) (PeekRunner.takePicture(messageId) ?: return) else null
            val startedAt = System.currentTimeMillis()
            val open = picture?.let { p -> { sealed: ByteArray -> if (System.currentTimeMillis() - startedAt > PICTURE_OPEN_BY_MS) null else PictureOpener.open(context, p.key, sealed) } }
            val video = picture?.video ?: (extras.getString("thumb_kind") == "video")
            val file = NotificationPicture.fetch(context, url, video, messageId, open) ?: return
            val inboxKey = "flutter.sis.push_inbox.$owner"
            val updated = synchronized(drawLock) {
                val next = PushInbox.setImage(prefs.getString(inboxKey, null), conversationId, messageId, file) ?: return
                prefs.edit().putString(inboxKey, next).commit()
                next
            }
            val again = Bundle(extras)
            again.remove("thumb_url")
            show(context, again, postSummaryNow = false, paced = false, redraw = true)
            NotificationPicture.prune(context, PushInbox.images(updated))
        } catch (e: Throwable) {
            android.util.Log.w("InstantPush", "picture failed: ${e.javaClass.simpleName}")
        }
    }

    private const val DRAWN_KEY = "flutter.sis.push_drawn"
    private const val DRAWN_MAX = 200

    private fun wasDrawn(prefs: android.content.SharedPreferences, key: String): Boolean = key in prefs.getString(DRAWN_KEY, "")!!.split(',')

    private fun rememberDrawn(prefs: android.content.SharedPreferences, key: String) {
        val old = prefs.getString(DRAWN_KEY, "")!!.split(',').filter { it.isNotEmpty() }
        prefs.edit().putString(DRAWN_KEY, (old + key).takeLast(DRAWN_MAX).joinToString(",")).commit()
    }

    // Smaller than this is not milliseconds: seconds, zero, negative or nonsense.
    private const val REAL_MS = 1_000_000_000_000L

    private fun serverSentAt(extras: Bundle): Long? = extras.getString("sent_at")?.toLongOrNull()?.takeIf { it > REAL_MS }

    /** When the message was sent: the server's "sent_at" (millis, text), else Firebase's "google.sent_time" (Long, sometimes text), else now. Never in the future (a wrong phone clock). */
    fun sentAt(extras: Bundle): Long {
        val now = System.currentTimeMillis()
        val sent = serverSentAt(extras)
            ?: extras.getString("google.sent_time")?.toLongOrNull()?.takeIf { it > REAL_MS }
            ?: extras.getLong("google.sent_time", 0L).takeIf { it > REAL_MS }
        return if (sent == null) now else minOf(sent, now)
    }

    /** Read in the app already: the saved chat list says every message up to this server time was read. Unknown = not read. */
    private fun wasRead(context: Context, owner: String?, conversationId: String, extras: Bundle): Boolean {
        if (owner == null) return false
        val sent = serverSentAt(extras) ?: return false
        val snapshot = try {
            File(context.filesDir, "chat_list.json").takeIf { it.exists() }?.readText()
        } catch (e: Exception) {
            null
        }
        return sent <= (PushInbox.readUpTo(snapshot, owner, conversationId) ?: return false)
    }

    /** A push that draws nothing may be the one that posts a burst's summary: post it only while a chat notification is still up. */
    private fun keepSummary(context: Context, prefs: android.content.SharedPreferences, owner: String?, postSummaryNow: Boolean) {
        val system = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (postSummaryNow && system.activeNotifications.any { it.notification.group == GROUP }) {
            postSummary(context, PushInbox.parse(prefs.getString("flutter.sis.push_inbox.$owner", null)))
        }
    }

    /** Whether the chat notification that is up still shows the general words for this push's line. */
    private fun showsGeneralWords(context: Context, prefs: android.content.SharedPreferences, owner: String?, conversationId: String, lineKey: String?): Boolean {
        val lines = PushInbox.find(PushInbox.parse(prefs.getString("flutter.sis.push_inbox.$owner", null)), conversationId)?.getJSONArray("l") ?: return false
        val line = (0 until lines.length()).map { lines.getJSONObject(it) }.firstOrNull { it.optString("m") == lineKey } ?: return false
        val system = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val posted = system.activeNotifications.firstOrNull { it.id == notificationId(conversationId) } ?: return false
        val style = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(posted.notification) ?: return false
        return style.messages.any { it.timestamp == line.optLong("a") && it.text?.toString() == context.getString(R.string.notification_fallback) }
    }

    /** [postSummaryNow] false when more pushes are queued behind this one: the last of them posts the group summary, which depends only on the stored inbox. [paced] false skips the pacing sleeps (a big queued burst must not outlast the receiver's time limit). */
    fun show(context: Context, extras: Bundle, postSummaryNow: Boolean = true, paced: Boolean = true, redraw: Boolean = false): Boolean =
        synchronized(drawLock) { drawChat(context, extras, postSummaryNow, paced, redraw) }

    /** [redraw] true: the same push drawn again once its picture is ready -- the stored inbox is used as it is (nothing is added, so a chat the member has read meanwhile stays gone) and the notification does not alert again. */
    private fun drawChat(context: Context, extras: Bundle, postSummaryNow: Boolean, paced: Boolean, redraw: Boolean): Boolean {
        try {
            val conversationId = extras.getString("conversation_id")
            val title = extras.getString("title")
            val locked = extras.getString("encrypted") == "true"
            // An encrypted chat shows the peeked text or the locked text (the server body is only a placeholder); its Reply goes to the app, see addEncryptedReply.
            val lockedText = context.getString(R.string.notification_fallback)
            val reaction = extras.getString("kind") == "reaction"
            val reactorId = extras.getString("reactor_id")
            val pushMessageId = extras.getString("message_id")
            // A reaction needs both ids in uuid shape, and a reaction by myself is dropped (defence in depth: the server never sends one).
            if (reaction && (reactorId == null || !UUID_SHAPE.matches(reactorId) || pushMessageId == null || !UUID_SHAPE.matches(pushMessageId) || reactorId == extras.getString("user_id"))) return false
            // The inbox line key: one line per reactor and message, so a changed emoji replaces it (PushInbox.add); "r:" never passes UUID_SHAPE, so it is never looked up as an older line.
            val lineKey = if (reaction) "r:$pushMessageId:$reactorId" else pushMessageId
            val text = when {
                // A private chat's reaction is generic until the peek opens it; a plain one is built from e/q/qk (the server body is English only).
                reaction -> if (locked) context.getString(R.string.reaction_generic) else reactionText(context, extras.getString("e"), extras.getString("q"), extras.getString("qk"))
                locked -> lockedText
                else -> extras.getString("body")
            }
            val hasFields = conversationId != null && title != null && text != null
            val chat = extras.getString("chat")
            val hasNotificationBlock = extras.keySet().any { it.startsWith("gcm.n.") || it.startsWith("gcm.notification.") }

            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val owner = prefs.getString("flutter.sis.push_inbox_owner", null)

            val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            val activities = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val appInForeground = !keyguard.isKeyguardLocked &&
                activities.runningAppProcesses?.any {
                    it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND &&
                        it.processName == context.packageName
                } == true

            if (!shouldPostNow(
                    hasNotificationBlock,
                    appInForeground,
                    owner,
                    extras.getString("user_id"),
                    NotificationManagerCompat.from(context).areNotificationsEnabled(),
                    hasFields,
                )
            ) {
                return false
            }
            if (conversationId == null || title == null || text == null) return false

            val id = notificationId(conversationId)

            // A push delivered twice changes nothing: no new time, no new sound, also after the chat was read. A reaction is keyed by Firebase's own message id (a changed emoji is a new push).
            val drawnKey = if (reaction) extras.getString("google.message_id") else pushMessageId
            val repeat = !redraw && drawnKey != null && wasDrawn(prefs, drawnKey)
            // A repeat is let through only when the posted line has general words and this push may bring the text.
            val mayBringText = repeat && locked && !reaction && showsGeneralWords(context, prefs, owner, conversationId, pushMessageId)
            if (!mayBringText && (repeat || (!redraw && !reaction && wasRead(context, owner, conversationId, extras)))) {
                keepSummary(context, prefs, owner, postSummaryNow)
                return false
            }

            // The inbox below always gets [text] (locked for an encrypted push); the real text only lives in memory.
            // Older lines of this chat whose text was lost with a dead process: ask the peek to read them back from the phone's store (memory only; max 50; uuid shape).
            val olderIds = if (locked && !reaction && !redraw && owner != null) {
                PushInbox.find(PushInbox.parse(prefs.getString("flutter.sis.push_inbox.$owner", null)), conversationId)?.getJSONArray("l")?.let { arr ->
                    (0 until arr.length()).map { arr.getJSONObject(it).optString("m") }
                        .filter { UUID_SHAPE.matches(it) && !peekedTexts.containsKey(it) }
                        .take(50)
                } ?: emptyList()
            } else {
                emptyList()
            }
            // A reaction's earlier peeked text must not outlive a replaced line whose new peek fails.
            if (reaction && !redraw) peekedTexts.remove(lineKey)
            val peeked = if (locked && !redraw) {
                PeekRunner.peek(context, extras, olderIds)?.let { t ->
                    // For a reaction the peek returns the emoji; the quote comes separately (memory only).
                    val shown = if (reaction) reactionText(context, t, pushMessageId?.let { PeekRunner.takeQuote(it) }, null) else t
                    lineKey?.let { peekedTexts[it] = shown }
                    shown
                }
            } else {
                null
            }
            // Really opened: private from now on, also with the app closed, whatever the push says about a group.
            if (peeked != null) PrivateChats.add(prefs, conversationId)
            // Still no text: the repeat changes nothing.
            if (mayBringText && peeked == null) {
                keepSummary(context, prefs, owner, postSummaryNow)
                return false
            }
            if (olderIds.isNotEmpty()) {
                extras.getString("message_id")?.let { PeekRunner.takeOlder(it) }?.forEach { (id, t) -> if (id in olderIds && t.isNotEmpty()) peekedTexts[id] = t }
            }
            // The name comes from this phone's own copy of the chat when it has one, never from the push alone.
            val localName = if (locked && !redraw) extras.getString("message_id")?.let { PeekRunner.takeName(it) } else null
            val shownTitle = localName ?: title
            val shownSender = localName ?: extras.getString("sender")

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.createNotificationChannel(
                    NotificationChannel(CHANNEL_SUMMARY, context.getString(R.string.channel_summary), NotificationManager.IMPORTANCE_LOW),
                )
                if (!legacyChannelsDeleted) {
                    // Builds before the per-chat tone channels left these four in the phone's settings.
                    LEGACY_CHANNELS.forEach { manager.deleteNotificationChannel(it) }
                    legacyChannelsDeleted = true
                }
            }
            val defaults = prefs.getString("flutter.sis.alert_defaults", null)
            val chats = prefs.getString("flutter.sis.alert_chats", null)
            val alert = withPushAlert(effectiveAlert(defaults, chats, conversationId), extras.getString("alert_sound"), extras.getString("alert_vibration"))
            val channel = ensureAlertChannel(context, alert)

            val tap = tapIntent(context, id, conversationId) ?: return false
            // As before the native takeover: a high-priority push (once drawn by Dart) alerts only when the shade has been quiet; any other push always alerted.
            val loud = !redraw && !mayBringText && (extras.getString("google.original_priority") != "high" || isLoud())

            val line = body(peeked ?: text, shownSender, !chat.isNullOrEmpty())
            // The unread total the server computed for this member (see the push
            // payload): shown by launchers that print a number on the icon. No
            // permission involved.
            val badge = extras.getString("badge")?.toIntOrNull() ?: 0
            // Huawei's launcher ignores setNumber: it needs its own call (no-op elsewhere).
            extras.getString("badge")?.toIntOrNull()?.let { HuaweiBadge.set(context, it) }
            // This push is stored in the inbox now, so the chat's notification lists every unread line.
            val ownerId = owner ?: return false
            val inboxKey = "flutter.sis.push_inbox.$ownerId"
            val inbox = if (redraw) (prefs.getString(inboxKey, null) ?: return false) else PushInbox.add(
                prefs.getString(inboxKey, null),
                conversationId,
                shownTitle,
                shownSender,
                chat,
                text,
                sentAt(extras),
                lineKey,
                extras.getString("sender_id")?.takeIf { it.isNotEmpty() },
            )
            // commit(), not apply(): written before Dart can read it, narrowing the read-modify-write race.
            if (!redraw) prefs.edit().putString(inboxKey, inbox).commit()
            val inboxChats = PushInbox.parse(inbox)
            val entry = PushInbox.find(inboxChats, conversationId) ?: return false
            val isGroup = entry.optBoolean("g")
            val avatar = avatarFor(context, ownerId, conversationId)
            val style = NotificationCompat.MessagingStyle(Person.Builder().setName(context.getString(R.string.person_you)).build())
            if (isGroup) {
                style.setConversationTitle(entry.optString("t"))
                style.setGroupConversation(true)
            }
            val lines = entry.getJSONArray("l")
            for (i in 0 until lines.length()) {
                val l = lines.getJSONObject(i)
                val name = l.optString("s").ifEmpty { if (isGroup) "" else entry.optString("t") }
                val person = if (name.isEmpty()) {
                    null
                } else {
                    Person.Builder().setName(name).apply {
                        if (!isGroup && avatar != null) setIcon(IconCompat.createWithBitmap(avatar))
                    }.build()
                }
                val message = NotificationCompat.MessagingStyle.Message(peekedTexts[l.optString("m")] ?: l.optString("x"), l.optLong("a"), person)
                // The picture of a photo/video line, once it has been fetched (NotificationPicture): shown by the system inside the message.
                NotificationPicture.uri(context, l.optString("i"))?.let { message.setData("image/jpeg", it) }
                style.addMessage(message)
            }
            val at = PushInbox.newestAt(entry)
            val notification = NotificationCompat.Builder(context, channel)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setColor(ContextCompat.getColor(context, R.color.notification_accent))
                .setContentTitle(entry.optString("t"))
                .setContentText(line)
                .setStyle(style)
                .setLargeIcon(avatar)
                .setAutoCancel(true)
                .setContentIntent(tap)
                .setGroup(GROUP)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(at)
                .setShowWhen(true)
                .apply { if (entry.optInt("n", 0) > 1) setSubText(context.getString(R.string.summary_many, entry.optInt("n"))) }
                .apply { if (!loud) setSilent(true).setOnlyAlertOnce(true) }
                .apply { if (badge > 0) setNumber(badge) }
                .apply {
                    // The phone's own lock-screen setting decides: full content, or only this public version (same for every chat).
                    setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                    setPublicVersion(
                        NotificationCompat.Builder(context, channel)
                            .setSmallIcon(R.drawable.ic_launcher_monochrome)
                            .setColor(ContextCompat.getColor(context, R.color.notification_accent))
                            .setContentTitle(context.getString(R.string.notification_public_title))
                            .setContentText(lockedText)
                            .setWhen(at)
                            .setShowWhen(true)
                            .build(),
                    )
                }
                .apply {
                    // The buttons need the action token the push carried; an older server sends none.
                    val token = extras.getString("action_token")
                    val url = extras.getString("action_url")
                    val userId = extras.getString("user_id")
                    // A plain push whose token does not allow `reply` is a chat that ever held a private message: the server refuses a plain reply there, so draw the locked Reply instead (the app locks and sends it).
                    val group = !chat.isNullOrEmpty()
                    val listed = PrivateChats.isPrivate(prefs, conversationId, group)
                    // Without a token a group gets the private Reply only when its own id is listed: a list that is not full adds no button, it only replaces the direct Reply.
                    var privateReply = locked || if (group) PrivateChats.refuses(prefs, conversationId, true) else listed
                    // A private chat's push gets the same Mark as read (its token signs mark_read only); no token, no button.
                    if (locked && !token.isNullOrEmpty() && url != null && url.startsWith("https://")) addMarkAsRead(context, this, conversationId, id, token, url)
                    if (!locked && !token.isNullOrEmpty() && url != null && url.startsWith("https://")) {
                        val canReply = !listed && tokenAllowsReply(token)
                        addActions(context, this, conversationId, id, token, url, canReply)
                        privateReply = !canReply
                    }
                    // A private chat: Reply handed to the app (never the function, never encrypted here).
                    if (privateReply && !userId.isNullOrEmpty()) addEncryptedReply(context, this, conversationId, userId, id)
                }
                .build()

            if (paced) pace()
            NotificationManagerCompat.from(context).notify(id, notification)
            if (!redraw && drawnKey != null) rememberDrawn(prefs, drawnKey)

            if (postSummaryNow) {
                if (paced) pace()
                postSummary(context, inboxChats)
            }
            markDrawEnd()
            return true
        } catch (e: Exception) {
            android.util.Log.w("InstantPush", "draw failed: ${e.javaClass.simpleName}")
            return false
        }
    }
}
