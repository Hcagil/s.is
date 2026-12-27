package com.esd.sis

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import kotlin.math.abs

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationRepeatTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
    private val OWNER = "0f0e0d0c-0b0a-4908-8706-050403020100"

    private val hours = 3600000L
    private val yesterday = System.currentTimeMillis() - 22 * hours

    @Before
    fun setUp() {
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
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
        val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER).commit()
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
        PeekRunner.override = { null }
    }

    @After
    fun tearDown() {
        PeekRunner.override = null
        AdminNotePeek.override = null
    }

    private fun push(chat: String, sentAt: Long, seq: Int, ct: Boolean = false): Intent {
        return Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("message_id", "00000000-0000-4000-8000-%012d".format(seq))
                    putString("conversation_id", chat)
                    putString("title", "Ann Sender")
                    putString("body", "placeholder")
                    putString("user_id", OWNER)
                    putString("encrypted", "true")
                    putString("google.original_priority", "high")
                    putString("google.delivered_priority", "high")
                    putLong("google.sent_time", sentAt)
                    if (ct) {
                        putString("ct", "AwogQmFzZTY0Q2lwaGVydGV4dA==")
                        putString("ot", "1")
                    }
                }
            )
        }
    }

    private fun near(expected: Long, actual: Long, what: String) {
        assertTrue(
            "$what: off by ${(actual - expected) / 60000} min",
            abs(actual - expected) <= 5000
        )
    }

    private fun receive(i: Intent) = PushArrivalReceiver().onReceive(app, i)

    private fun posted(chat: String) = shadowOf(manager).getNotification(InstantPush.notificationId(chat))

    private fun lines(n: android.app.Notification) = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)!!.messages

    private val INBOX = "flutter.sis.push_inbox." + OWNER
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

    private fun reaction(chat: String, emoji: String, googleId: String?): Intent {
        return Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("kind", "reaction")
                    putString("message_id", "00000000-0000-4000-8000-000000000077")
                    putString("reactor_id", "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d")
                    putString("conversation_id", chat)
                    putString("title", "Ann Sender")
                    putString("body", "x")
                    putString("user_id", OWNER)
                    putString("e", emoji)
                    googleId?.let { putString("google.message_id", it) }
                    putString("google.original_priority", "high")
                    putString("google.delivered_priority", "high")
                }
            )
        }
    }

    @Test
    fun `the same push again leaves the notification untouched`() {
        val intent = push("chat1", System.currentTimeMillis(), 1)
        receive(intent)
        val n1 = posted("chat1")!!
        receive(intent)
        assertSame(n1, posted("chat1"))
    }

    @Test
    fun `the same push again keeps the summary's time and makes no sound`() {
        val intent = push("chat2", yesterday, 1)
        receive(intent)
        val s1 = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        receive(intent)
        val s2 = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        near(yesterday, s2.`when`, "summary")
        assertEquals(s1.`when`, s2.`when`)
        assertEquals(android.app.Notification.GROUP_ALERT_CHILDREN, s2.groupAlertBehavior)
        assertEquals(InstantPush.CHANNEL_SUMMARY, s2.channelId)
    }

    @Test
    fun `the same push after the shade was cleared posts nothing`() {
        val intent = push("chat3", System.currentTimeMillis(), 1)
        receive(intent)
        manager.cancelAll()
        receive(intent)
        assertNull(posted("chat3"))
        assertNull(shadowOf(manager).getNotification(InstantPush.SUMMARY_ID))
    }

    @Test
    fun `the same push after the chat was read posts nothing`() {
        val intent = push("chat4", System.currentTimeMillis(), 1)
        receive(intent)
        prefs.edit().putString(INBOX, PushInbox.remove(prefs.getString(INBOX, null), "chat4")).commit()
        manager.cancelAll()
        receive(intent)
        assertNull(posted("chat4"))
    }

    @Test
    fun `the same push after a reply posts nothing`() {
        val intent = push("chat5", System.currentTimeMillis(), 1)
        receive(intent)
        NotificationActionReceiver().afterAction(app, "chat5", true, "ok", true)
        manager.cancelAll()
        receive(intent)
        assertNull(posted("chat5"))
    }

    @Test
    fun `a repeat that ends a burst still leaves the summary`() {
        val e = push("chat6", System.currentTimeMillis(), 1).extras!!
        InstantPush.show(app, e, postSummaryNow = false, paced = false, redraw = false)
        assertNull(shadowOf(manager).getNotification(InstantPush.SUMMARY_ID))
        InstantPush.show(app, e, postSummaryNow = true, paced = false, redraw = false)
        assertNotNull(shadowOf(manager).getNotification(InstantPush.SUMMARY_ID))
    }

    @Test
    fun `a second message still posts`() {
        val sentAt1 = yesterday
        val intent1 = push("chat7", sentAt1, 1)
        receive(intent1)
        val n1 = posted("chat7")!!
        val sentAt2 = System.currentTimeMillis()
        val intent2 = push("chat7", sentAt2, 2)
        receive(intent2)
        val n2 = posted("chat7")!!
        assertNotSame(n1, n2)
        val msgs = lines(n2)
        assertEquals(2, msgs.size)
        near(sentAt2, n2.`when`, "second")
    }

    @Test
    fun `a changed reaction still posts, the same reaction again does not`() {
        val intentA = reaction("chat8", "A", "g-1")
        receive(intentA)
        val n1 = posted("chat8")!!
        val intentB = reaction("chat8", "B", "g-2")
        receive(intentB)
        val n2 = posted("chat8")!!
        assertNotSame(n1, n2)
        assertTrue(lines(n2).last().text.toString().contains("B"))
        val intentB2 = reaction("chat8", "B", "g-2")
        receive(intentB2)
        assertSame(n2, posted("chat8"))
    }

    @Test
    fun `general words first, then the same push with the text - the text comes in`() {
        // Its own id: an opened text stays in memory by message id, across test classes.
        PeekRunner.override = { null }
        receive(push("chat9", yesterday, 901, ct = true))
        assertEquals("New message", lines(posted("chat9")!!).last().text.toString())
        PeekRunner.override = { "the real text" }
        receive(push("chat9", yesterday, 901, ct = true))
        val n = posted("chat9")!!
        assertEquals("the real text", lines(n).last().text.toString())
        assertEquals(1, lines(n).size)
        near(yesterday, n.`when`, "chat")
    }
}
