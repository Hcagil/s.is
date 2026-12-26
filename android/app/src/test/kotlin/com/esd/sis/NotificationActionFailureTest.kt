package com.esd.sis

import android.Manifest
import android.app.ActivityManager
import android.app.Application
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput
import androidx.test.core.app.ApplicationProvider
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowLooper

/**
 * Tests for failure scenarios when marking a notification as read.
 */
private const val M1 = "6f1b7c1e-2a55-4c1f-9e0a-0d7f7b1a2c3d"
private const val M2 = "7e2c8d2f-3b66-5d2f-0a1b-1e8f9a2b3c4d"
private val TOK = fixtureActionToken("mark_read", "reply")
private const val URL = "https://project.example/functions/v1/notification-action"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationActionFailureTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val chat = "c-private-chat"
    private val chatId = InstantPush.notificationId(chat)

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
        ShadowLog.clear()
    }

    private fun push(token: String? = TOK, url: String? = URL, msg: String = M1, body: String = "hello there") =
        Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("message_id", msg)
                    putString("conversation_id", chat)
                    putString("title", "Edge Team")
                    putString("body", body)
                    putString("sender", "Ann Sender")
                    putString("chat", "Edge Team")
                    putString("user_id", "member-a")
                    putString("google.original_priority", "normal")
                    putString("google.delivered_priority", "normal")
                    if (token != null) putString("action_token", token)
                    if (url != null) putString("action_url", url)
                },
            )
        }

    private fun arrives(token: String? = TOK, url: String? = URL, msg: String = M1, body: String = "hello there") =
        PushArrivalReceiver().onReceive(app, push(token, url, msg, body))

    private fun posted() = shadowOf(manager).getNotification(chatId)

    private fun lines(n: android.app.Notification) =
        NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)
            ?.messages?.map { it.text.toString() }
            ?: listOf(n.extras.getCharSequence(NotificationCompat.EXTRA_TEXT).toString())

    private fun waitFor(what: String, check: () -> Boolean) {
        val until = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            if (check()) return
            Thread.sleep(25)
        }
        throw AssertionError("timed out waiting for: $what")
    }

    private fun tapReply(url: String, text: String) {
        val intent = NotificationActionReceiver.intentFor(app, chat, TOK, url, true)
        RemoteInput.addResultsToIntent(
            arrayOf(RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).build()),
            intent,
            Bundle().apply { putCharSequence(NotificationActionReceiver.KEY_REPLY, text) },
        )
        app.sendBroadcast(intent)
        ShadowLooper.idleMainLooper()
    }

    private fun tapMarkRead(url: String) {
        app.sendBroadcast(NotificationActionReceiver.intentFor(app, chat, TOK, url, false))
        ShadowLooper.idleMainLooper()
    }

    @Test
    fun `server refuses - messages stay and one line says it was not marked`() {
        arrives()
        tapMarkRead("http://127.0.0.1:9/refused")
        waitFor("the failure line") {
            posted()?.let { n -> lines(n).any { it.contains("Not marked as read") } } == true
        }
        val n = posted()!!
        assertTrue(lines(n).any { it.contains("hello there") })
        assertEquals(1, lines(n).count { it.contains("Not marked as read") })
    }

    @Test
    fun `no internet - messages stay and the line is added`() {
        arrives()
        tapMarkRead("https://127.0.0.1:1/x")
        waitFor("the failure line") {
            posted()?.let { n -> lines(n).any { it.contains("Not marked as read") } } == true
        }
        val n = posted()!!
        assertTrue(lines(n).any { it.contains("hello there") })
        assertEquals(1, lines(n).count { it.contains("Not marked as read") })
    }

    @Test
    fun `a locked phone shows no content after a failed mark read`() {
        arrives()
        val nBefore = posted()!!
        val visibilityBefore = nBefore.visibility
        val publicTitleBefore = nBefore.publicVersion!!.extras.getCharSequence("android.title")?.toString()
        val publicTextBefore = nBefore.publicVersion!!.extras.getCharSequence("android.text")?.toString()
        tapMarkRead("http://127.0.0.1:9/refused")
        waitFor("the failure line") {
            posted()?.let { n -> lines(n).any { it.contains("Not marked as read") } } == true
        }
        val nAfter = posted()!!
        assertEquals(visibilityBefore, nAfter.visibility)
        assertEquals(publicTitleBefore, nAfter.publicVersion!!.extras.getCharSequence("android.title")?.toString())
        assertEquals(publicTextBefore, nAfter.publicVersion!!.extras.getCharSequence("android.text")?.toString())
        assertFalse(publicTextBefore?.contains("hello there") ?: true)
    }

    @Test
    fun `after a failed mark read, Reply still needs an unlock`() {
        arrives()
        tapMarkRead("http://127.0.0.1:9/refused")
        waitFor("the failure line") { posted()?.let { n -> lines(n).any { it.contains("Not marked as read") } } == true }
        val (markRead, reply) = posted()!!.actions!!.toList()
        assertTrue("Reply must require unlock", reply.isAuthenticationRequired)
        assertFalse("Mark as read must not", markRead.isAuthenticationRequired)
    }
}
