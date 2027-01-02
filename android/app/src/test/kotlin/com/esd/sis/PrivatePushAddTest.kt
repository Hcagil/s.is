package com.esd.sis

import android.Manifest
import android.app.ActivityManager
import android.app.Application
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Tests that a private push conversation id is added to the list stored in
 * FlutterSharedPreferences under key "flutter.sis.private_chats" when a push
 * with private text is REALLY opened (PeekRunner.override returns a text).
 * The group field of the push does not matter; a push not locked or not opened adds nothing.
 */
private const val OWNER2 = "member-b"
private const val SECRET2 = "secret message for test"
private const val CHAT_ID = "chat-123"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PrivatePushAddTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val asked = mutableListOf<Bundle>()

    @Before
    fun setUp() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(manager).setNotificationsEnabled(true)
        val am = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        shadowOf(am).setProcesses(
            listOf(
                ActivityManager.RunningAppProcessInfo().apply {
                    processName = app.packageName
                    pid = android.os.Process.myPid()
                    importance = ActivityManager.RunningAppProcessInfo.IMPORTANCE_CACHED
                },
            ),
        )
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER2).commit()
        // No secure lock: Reply would be offered, so its absence means the lock rule.
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
        peekReturns(SECRET2)
    }

    @After
    fun tearDown() {
        PeekRunner.override = null
    }

    private fun peekReturns(text: String?) {
        PeekRunner.override = { b -> asked.add(b); text }
    }

    private fun extras(
        chat: String,
        encrypted: String? = "true",
        ct: String? = "AwogQmFzZTY0Q2lwaGVydGV4dA==",
        ot: String? = "1",
    ) = Bundle().apply {
        putString("message_id", java.util.UUID.randomUUID().toString())
        putString("conversation_id", chat)
        putString("title", "Ann Sender")
        putString("body", "server placeholder body")
        putString("sender", "Ann Sender")
        putString("user_id", OWNER2)
        putString("google.original_priority", "normal")
        putString("google.delivered_priority", "normal")
        putString("action_token", "v1.ticket-for-chat.sig")
        putString("action_url", "https://project.example/functions/v1/notification-action")
        if (encrypted != null) putString("encrypted", encrypted)
        if (ct != null) putString("ct", ct)
        if (ot != null) putString("ot", ot)
    }

    private fun show(b: Bundle): Notification {
        InstantPush.show(app, b)
        return shadowOf(manager).getNotification(InstantPush.notificationId(b.getString("conversation_id")!!))!!
    }

    private fun listed(): List<String> {
        val json = prefs.getString("flutter.sis.private_chats", null) ?: return emptyList()
        return try {
            val arr = JSONArray(json)
            List(arr.length()) { i -> arr.getString(i) }
        } catch (e: Exception) {
            emptyList()
        }
    }

    /** A plain 1 to 1 push whose ticket allows a direct Reply. */
    private fun plain() = extras(CHAT_ID, encrypted = null, ct = null, ot = null).apply {
        putString("action_token", fixtureActionToken("mark_read", "reply"))
    }

    private fun broadcasts(n: Notification) =
        n.actions.orEmpty().filter { shadowOf(it.actionIntent).isBroadcastIntent }.map { it.title.toString() }

    private fun replyActivity(n: Notification): String? {
        val pi = shadowOf(n.actions.single { it.title.toString() == "Reply" }.actionIntent)
        check(pi.isActivityIntent) { "Reply must be an activity PendingIntent" }
        return pi.savedIntent.component?.className
    }

    @Test
    fun `opened private push of a 1 to 1 adds the chat`() {
        val b = extras(CHAT_ID)
        show(b)
        assertTrue(listed().contains(CHAT_ID))
        assertEquals(1, asked.size)
        assertEquals(CHAT_ID, asked.single().getString("conversation_id"))
    }

    @Test
    fun `push that only claims to be encrypted adds nothing`() {
        peekReturns(null)
        val b = extras(CHAT_ID)
        show(b)
        assertTrue(listed().isEmpty())
        assertEquals(1, asked.size)
    }

    @Test
    fun `opened locked text with the group field adds the chat`() {
        val b = extras(CHAT_ID)
        b.putString("chat", "Edge Team")
        show(b)
        assertEquals("the locked text was asked for", 1, asked.size)
        assertEquals("opened locked text must list the chat, whatever the group field says", listOf("*", CHAT_ID), listed())
    }

    @Test
    fun `after an opened locked text with the group field the next plain push gets the private Reply`() {
        prefs.edit().putString("flutter.sis.private_chats", "[]").commit()
        val first = extras(CHAT_ID)
        first.putString("chat", "Edge Team")
        show(first)
        val n = show(plain())
        assertEquals("the plain push must get the private Reply", listOf("Mark as read"), broadcasts(n))
        assertEquals(EncryptedReplyActivity::class.java.name, replyActivity(n))
    }

    @Test
    fun `control - with no locked text before, the plain push gets the direct Reply`() {
        prefs.edit().putString("flutter.sis.private_chats", "[]").commit()
        val n = show(plain())
        assertEquals(listOf("Mark as read", "Reply"), broadcasts(n))
    }

    @Test
    fun `group push that only claims to be locked adds nothing`() {
        peekReturns(null)
        val b = extras("group-chat")
        b.putString("chat", "Edge Team")
        show(b)
        assertEquals(1, asked.size)
        assertTrue(listed().isEmpty())
    }

    @Test
    fun `plain group push adds nothing`() {
        val b = extras("group-chat", encrypted = null, ct = null, ot = null)
        b.putString("chat", "Edge Team")
        show(b)
        assertEquals(0, asked.size)
        assertTrue(listed().isEmpty())
    }

    @Test
    fun `a second opened chat keeps the incomplete mark`() {
        show(extras(CHAT_ID))
        show(extras("chat-456"))
        assertEquals(listOf("*", CHAT_ID, "chat-456"), listed())
    }

    @Test
    fun `a full list gets no incomplete mark`() {
        prefs.edit().putString("flutter.sis.private_chats", "[]").commit()
        show(extras(CHAT_ID))
        assertEquals(listOf(CHAT_ID), listed())
    }

    @Test
    fun `after a list begun by a notification another 1 to 1 gets the private Reply`() {
        show(extras(CHAT_ID))
        val n = show(plain().apply { putString("conversation_id", "chat-789") })
        assertEquals(listOf("Mark as read"), broadcasts(n))
        assertEquals(EncryptedReplyActivity::class.java.name, replyActivity(n))
    }

    @Test
    fun `adding keeps the ids already listed`() {
        prefs.edit().putString("flutter.sis.private_chats", """["old"]""").commit()
        val b = extras(CHAT_ID)
        show(b)
        val list = listed()
        assertEquals(2, list.size)
        assertTrue(list.contains("old"))
        assertTrue(list.contains(CHAT_ID))
    }
}
