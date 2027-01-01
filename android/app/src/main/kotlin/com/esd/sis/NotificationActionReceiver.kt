package com.esd.sis

import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import org.json.JSONObject

/**
 * The "Mark as read" and "Reply" buttons of a notification the native InstantPush drew (a closed app,
 * where no Dart runs). Sends the tapped button to the notification-action function with the action
 * token the push carried, then updates the notification.
 */
class NotificationActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "com.esd.sis.NOTIFICATION_ACTION"
        const val EXTRA_TOKEN = "token"
        const val EXTRA_URL = "url"
        const val EXTRA_CONVERSATION = "conversation_id"
        const val EXTRA_REPLY = "reply"
        const val KEY_REPLY = "sis_reply"
        const val MAX_REPLY = 4000

        fun intentFor(context: Context, conversationId: String, token: String, url: String, reply: Boolean): Intent {
            return Intent(context, NotificationActionReceiver::class.java)
                .setAction(ACTION)
                .setData(android.net.Uri.parse("sis-action://" + (if (reply) "reply" else "read") + "/" + conversationId))
                .putExtra(EXTRA_TOKEN, token)
                .putExtra(EXTRA_URL, url)
                .putExtra(EXTRA_CONVERSATION, conversationId)
                .putExtra(EXTRA_REPLY, reply)
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val conversationId = intent.getStringExtra(EXTRA_CONVERSATION)
        val token = intent.getStringExtra(EXTRA_TOKEN)
        val url = intent.getStringExtra(EXTRA_URL)
        if (conversationId.isNullOrEmpty() || token.isNullOrEmpty() || url.isNullOrEmpty()) return

        val reply = intent.getBooleanExtra(EXTRA_REPLY, false)
        val text = if (reply) {
            RemoteInput.getResultsFromIntent(intent)?.getCharSequence(KEY_REPLY)?.toString()?.trim()
        } else null

        if (reply && (text.isNullOrEmpty() || text.length > MAX_REPLY)) return

        val seen = linesNow(context, conversationId)

        // Below API 31 the system cannot hold a Reply behind the unlock; a notification drawn by an older build (or before a lock was set) still has the button. Refused while the phone is locked: nothing is sent, the chat shows the "not sent" line.
        val refused = reply && Build.VERSION.SDK_INT < Build.VERSION_CODES.S &&
            (context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isDeviceLocked

        // A private chat, also one listed after this notification was drawn: never a direct post. The same "not sent" line as the server's refusal, and the app gets the text (memory only).
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val owner = prefs.getString("flutter.sis.push_inbox_owner", null)
        val group = PushInbox.find(PushInbox.parse(prefs.getString("flutter.sis.push_inbox.$owner", null)), conversationId)?.optBoolean("g") == true
        val private = reply && PrivateChats.isPrivate(prefs, conversationId, group)
        if (private && !refused && owner != null) EncryptedReplyInbox.add(EncryptedReply(java.util.UUID.randomUUID().toString(), conversationId, owner, text!!))

        val pending = goAsync()
        Thread {
            try {
                // Off the main thread also when refused: afterAction waits for the draw lock, and a draw may be waiting for the main thread.
                if (refused || private) afterAction(context, conversationId, true, text, false, seen)
                else work(context, conversationId, token, url, reply, text, seen)
            } catch (e: Exception) {
                Log.w("NotificationAction", "failed: ${e.javaClass.simpleName}")
            } finally {
                pending.finish()
            }
        }.start()
    }

    private fun work(context: Context, conversationId: String, token: String, url: String, reply: Boolean, text: String?, seen: Set<String>) {
        val body = ActionClient.requestBody(token, conversationId, reply, if (reply) java.util.UUID.randomUUID().toString() else null, text)
        var result = ActionClient.post(url, body)
        if (result == ActionResult.RETRY) {
            // Same body, so the same message id: the server never stores a reply twice.
            result = ActionClient.post(url, body)
        }
        afterAction(context, conversationId, reply, text, result == ActionResult.DONE, seen)
    }

    /** The keys of this chat's waiting lines now: what the member had in front of them at the tap. */
    private fun linesNow(context: Context, conversationId: String): Set<String> {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val owner = prefs.getString("flutter.sis.push_inbox_owner", null) ?: return emptySet()
        val chat = PushInbox.find(PushInbox.parse(prefs.getString("flutter.sis.push_inbox.$owner", null)), conversationId) ?: return emptySet()
        val lines = chat.getJSONArray("l")
        return (0 until lines.length()).map { PushInbox.lineKey(lines.getJSONObject(it)) }.toSet()
    }

    internal fun afterAction(context: Context, conversationId: String, reply: Boolean, text: String?, done: Boolean, seen: Set<String>? = null) {
        InstantPush.exclusive {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val owner = prefs.getString("flutter.sis.push_inbox_owner", null) ?: return@exclusive
            val key = "flutter.sis.push_inbox.$owner"
            val raw = prefs.getString(key, null)
            val chat = PushInbox.find(PushInbox.parse(raw), conversationId)
            val manager = NotificationManagerCompat.from(context)
            val id = InstantPush.notificationId(conversationId)

            if (reply && !done) {
                // The reply box keeps spinning until the notification is replaced.
                val line = context.getString(R.string.action_not_sent) + (if (text != null) ": " + text else "")
                val newer = chat != null && seen != null && chat.getJSONArray("l").let { l -> (0 until l.length()).any { PushInbox.lineKey(l.getJSONObject(it)) !in seen } }
                if (chat == null) {
                    manager.cancel(id)
                } else if (!newer || !addLine(context, id, line)) {
                    showLine(context, chat, id, conversationId, line, failed = true)
                }
                return@exclusive
            }

            if (!done) {
                // Same id: the lines and buttons stay, one short line says the tap did nothing.
                addLine(context, id, context.getString(R.string.action_mark_read_failed))
                return@exclusive
            }

            val inbox = if (seen == null) PushInbox.remove(raw, conversationId) else PushInbox.removeLines(raw, conversationId, seen)
            prefs.edit().putString(key, inbox).commit()
            val rest = PushInbox.find(PushInbox.parse(inbox), conversationId)
            if (rest == null) manager.cancel(id)
            InstantPush.postSummary(context, PushInbox.parse(inbox))

            if (rest != null) {
                // Newer messages arrived meanwhile: they stay, the ones seen at the tap go.
                val lines = rest.getJSONArray("l")
                addLine(context, id, if (reply) text else null, (0 until lines.length()).map { lines.getJSONObject(it).optLong("a") }.toSet())
            } else if (reply && chat != null) {
                showLine(context, chat, id, conversationId, text!!, failed = false)
            }
        }
    }

    /** Posts the chat's notification that is up now again, under the same id, with one more line. Recovered from what is posted, so its lock-screen version and buttons stay as they are. */
    private fun addLine(context: Context, id: Int, line: String?, keep: Set<Long>? = null): Boolean {
        val system = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val posted = system.activeNotifications.firstOrNull { it.id == id }?.notification ?: return false
        val old = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(posted) ?: return false
        val style = NotificationCompat.MessagingStyle(old.user)
        style.setConversationTitle(old.conversationTitle)
        style.setGroupConversation(old.isGroupConversation)
        // With `keep` the tap worked and the seen lines go. Without it `line` is our own failure line: a second failed tap keeps one, not two.
        old.messages.filter { if (keep != null) it.timestamp in keep else it.text.toString() != line }.forEach { style.addMessage(it) }
        if (line != null) style.addMessage(line, System.currentTimeMillis(), null as Person?)
        val notification = NotificationCompat.Builder(context, posted)
            .setStyle(style)
            .setContentText(line ?: style.messages.lastOrNull()?.text)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            // Lines were dropped: the "N new messages" note counts what stays.
            .apply { if (keep != null) setSubText(if (keep.size > 1) context.getString(R.string.summary_many, keep.size) else null) }
            .build()
        NotificationManagerCompat.from(context).notify(id, notification)
        return true
    }

    private fun showLine(context: Context, chat: JSONObject, id: Int, conversationId: String, line: String, failed: Boolean) {
        val builder = NotificationCompat.Builder(context, InstantPush.CHANNEL_SUMMARY)
            .setSmallIcon(R.drawable.ic_launcher_monochrome)
            .setColor(ContextCompat.getColor(context, R.color.notification_accent))
            .setContentTitle(chat.optString("t"))
            .setContentText(line)
            .setStyle(
                NotificationCompat.MessagingStyle(Person.Builder().setName(context.getString(R.string.person_you)).build()).also {
                    if (chat.optBoolean("g")) {
                        it.setConversationTitle(chat.optString("t"))
                        it.setGroupConversation(true)
                    }
                    it.addMessage(line, System.currentTimeMillis(), null as Person?)
                },
            )
            .setGroup(InstantPush.GROUP)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(InstantPush.tapIntent(context, id, conversationId))

        // A failed reply leaves the chat's own notification: it keeps the time of its newest message. A sent reply is sent now.
        if (failed) builder.setWhen(PushInbox.newestAt(chat))

        if (!failed) {
            builder.setTimeoutAfter(8000)
        }

        NotificationManagerCompat.from(context).notify(id, builder.build())
    }
}
