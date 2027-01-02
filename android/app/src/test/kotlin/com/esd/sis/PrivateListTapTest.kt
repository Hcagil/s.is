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
import androidx.test.core.app.ApplicationProvider
import androidx.core.app.RemoteInput
import androidx.core.app.NotificationCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import org.json.JSONObject
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread


@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PrivateListTapTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var seq = 0
    private val payloads = JSONObject(File("../../test/fixtures/push/android_data_payloads.json").readText())
    private val TOK = fixtureActionToken("mark_read", "reply")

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
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", "member-a").commit()
        val keyguard = shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager)
        keyguard.setIsDeviceSecure(false)
        keyguard.setIsDeviceLocked(false)
        InstantPush.resetPacing()
        EncryptedReplyInbox.take() // clear any pending replies
    }

    private fun draw(payload: String, chat: String, token: String): Notification {
        val b = Bundle().apply {
            val obj = payloads.getJSONObject(payload)
            for (key in obj.keys()) {
                if (key != "sent_at") putString(key, obj.getString(key))
            }
            putString("conversation_id", chat)
            putString("user_id", "member-a")
            putString("message_id", "00000000-0000-4000-8000-%012d".format(++seq))
            putString("action_token", token)
            putString("action_url", "https://project.example/functions/v1/notification-action")
            putString("google.original_priority", "normal")
            putString("google.delivered_priority", "normal")
        }
        PushArrivalReceiver().onReceive(app, Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(b) })
        return shadowOf(manager).getNotification(InstantPush.notificationId(chat))!!
    }

    private fun list(vararg ids: String) {
        prefs.edit().putString(PRIVATE_CHATS_KEY, org.json.JSONArray(ids.toList()).toString()).commit()
    }

    private class CountingServer : AutoCloseable {
        private val socket = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
        val connections = AtomicInteger()
        val url = "https://127.0.0.1:${socket.localPort}/notification-action"
        init {
            thread(isDaemon = true) {
                while (!socket.isClosed) {
                    runCatching { socket.accept().use { connections.incrementAndGet() } }
                }
            }
        }
        override fun close() = socket.close()
    }

    private fun tapReply(chat: String, url: String, text: String) {
        val intent = NotificationActionReceiver.intentFor(app, chat, TOK, url, true)
        RemoteInput.addResultsToIntent(
            arrayOf(RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).build()),
            intent,
            Bundle().apply { putCharSequence(NotificationActionReceiver.KEY_REPLY, text) },
        )
        app.sendBroadcast(intent)
        ShadowLooper.idleMainLooper()
    }

    private fun outcome(server: CountingServer): List<Map<String, String>> {
        val got = mutableListOf<Map<String, String>>()
        val until = System.currentTimeMillis() + 5_000
        while (System.currentTimeMillis() < until && got.isEmpty() && server.connections.get() == 0) {
            ShadowLooper.idleMainLooper()
            got += EncryptedReplyInbox.take()
            Thread.sleep(25)
        }
        Thread.sleep(500)
        ShadowLooper.idleMainLooper()
        got += EncryptedReplyInbox.take()
        return got
    }

    private fun assertPrivateRoad(got: List<Map<String, String>>, server: CountingServer, chat: String) {
        assertEquals("direct posts", 0, server.connections.get())
        val lines = mutableListOf<String>()
        val until = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            val n = shadowOf(manager).getNotification(InstantPush.notificationId(chat))
            if (n != null) {
                val msgs = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)?.messages?.map { it.text.toString() }
                    ?: listOf(n.extras.getCharSequence(NotificationCompat.EXTRA_TEXT).toString())
                if (msgs.any { it.contains("Not sent: typed words") }) {
                    lines.addAll(msgs)
                    break
                }
            }
            Thread.sleep(25)
        }
        assertTrue("no Not sent notice: $lines", lines.any { it.contains("Not sent: typed words") })
        val gotEmpty = got.isEmpty()
        assertTrue("inbox not empty: $got", gotEmpty)
        assertTrue("inbox not empty later", EncryptedReplyInbox.take().isEmpty())
    }

    private fun assertDirect(got: List<Map<String, String>>, server: CountingServer) {
        assertTrue("no direct post", server.connections.get() > 0)
        assertTrue(got.isEmpty())
    }

    @Test
    fun `marked after it was drawn, 1 to 1, private road`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("direct_full", "c-tp-1", TOK)
            list("c-tp-1")
            tapReply("c-tp-1", server.url, "typed words")
            val got = outcome(server)
            assertPrivateRoad(got, server, "c-tp-1")
        }
    }

    @Test
    fun `marked after it was drawn, group, private road`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("group_full", "c-tp-2", TOK)
            list("c-tp-2")
            tapReply("c-tp-2", server.url, "typed words")
            val got = outcome(server)
            assertPrivateRoad(got, server, "c-tp-2")
        }
    }

    @Test
    fun `list unreadable at tap, 1 to 1, private road`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("direct_full", "c-tp-3", TOK)
            prefs.edit().putString(PRIVATE_CHATS_KEY, "not json").commit()
            tapReply("c-tp-3", server.url, "typed words")
            val got = outcome(server)
            assertPrivateRoad(got, server, "c-tp-3")
        }
    }

    @Test
    fun `list of the wrong type at tap, 1 to 1, private road`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("direct_full", "c-tp-4", TOK)
            prefs.edit().putInt(PRIVATE_CHATS_KEY, 7).commit()
            tapReply("c-tp-4", server.url, "typed words")
            val got = outcome(server)
            assertPrivateRoad(got, server, "c-tp-4")
        }
    }

    @Test
    fun `control - unmarked 1 to 1 posts directly`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("direct_full", "c-tp-5", TOK)
            // no list change
            tapReply("c-tp-5", server.url, "typed words")
            val got = outcome(server)
            assertDirect(got, server)
        }
    }

    @Test
    fun `control - list missing at tap, 1 to 1 already on screen posts directly`() {
        CountingServer().use { server ->
            list("other")
            draw("direct_full", "c-tp-8", TOK)
            prefs.edit().remove(PRIVATE_CHATS_KEY).commit()
            tapReply("c-tp-8", server.url, "typed words")
            val got = outcome(server)
            assertDirect(got, server)
        }
    }

    @Test
    fun `incomplete list, 1 to 1 not listed, already on screen posts directly`() {
        CountingServer().use { server ->
            list("other")
            draw("direct_full", "c-tp-20", TOK)
            list("*", "other")
            tapReply("c-tp-20", server.url, "typed words")
            assertDirect(outcome(server), server)
        }
    }

    @Test
    fun `incomplete list, 1 to 1 listed, private road`() {
        CountingServer().use { server ->
            list("other")
            draw("direct_full", "c-tp-21", TOK)
            list("*", "c-tp-21")
            tapReply("c-tp-21", server.url, "typed words")
            assertPrivateRoad(outcome(server), server, "c-tp-21")
        }
    }

    @Test
    fun `the incomplete mark is not a chat id at the tap`() {
        list("*", "other")
        assertFalse(PrivateChats.refuses(prefs, "*", false))
        assertFalse(PrivateChats.refuses(prefs, "*", true))
        assertTrue(PrivateChats.refuses(prefs, "other", false))
    }

    @Test
    fun `control - unmarked group posts directly`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("group_full", "c-tp-6", TOK)
            // no list change
            tapReply("c-tp-6", server.url, "typed words")
            val got = outcome(server)
            assertDirect(got, server)
        }
    }

    @Test
    fun `control - group with unreadable list posts directly`() {
        CountingServer().use { server ->
            list("other")
            val n = draw("group_full", "c-tp-7", TOK)
            prefs.edit().putString(PRIVATE_CHATS_KEY, "not json").commit()
            tapReply("c-tp-7", server.url, "typed words")
            val got = outcome(server)
            assertDirect(got, server)
        }
    }
}
