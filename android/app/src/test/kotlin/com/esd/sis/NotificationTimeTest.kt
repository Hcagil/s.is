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
class NotificationTimeTest {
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

    private fun push(chat: String, sentAt: Long, seq: Int): Intent {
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

    @Test
    fun `control - a push sent now shows now`() {
        val sentAt = System.currentTimeMillis()
        val intent = push("chat-now", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-now"))!!
        near(sentAt, n.`when`, "notification.when")
    }

    @Test
    fun `a late push of a locked chat shows when the message was sent`() {
        val sentAt = yesterday
        val intent = push("chat-late-1", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-late-1"))!!
        val messages = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)!!.messages
        assertEquals("New message", messages.last().text.toString())
        near(sentAt, n.`when`, "notification.when")
    }

    @Test
    fun `the message line of a late push carries the send time`() {
        val sentAt = yesterday
        val intent = push("chat-late-2", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-late-2"))!!
        val timestamp = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)!!.messages.last().timestamp
        near(sentAt, timestamp, "message.timestamp")
    }

    @Test
    fun `the lock screen version of a late push carries the send time`() {
        val sentAt = yesterday
        val intent = push("chat-late-3", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-late-3"))!!
        val pub = n.publicVersion!!
        near(sentAt, pub.`when`, "public.when")
    }

    @Test
    fun `the group summary carries the send time of the newest message`() {
        val sentAt = yesterday
        val intent = push("chat-summary", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        near(sentAt, n.`when`, "summary.when")
    }

    @Test
    fun `drawing the same push again keeps the send time`() {
        val sentAt = yesterday
        val intent = push("chat-redraw", sentAt, 1)
        PushArrivalReceiver().onReceive(app, intent)
        val extras = intent.extras!!
        val result = InstantPush.show(app, extras, postSummaryNow = false, paced = false, redraw = true)
        assertTrue(result)
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-redraw"))!!
        near(sentAt, n.`when`, "redraw.when")
    }

    @Test
    fun `a second message does not move the time of the first line`() {
        val sentAt1 = yesterday
        val intent1 = push("chat-multi-1", sentAt1, 1)
        PushArrivalReceiver().onReceive(app, intent1)
        val n1 = shadowOf(manager).getNotification(InstantPush.notificationId("chat-multi-1"))!!
        val t1 = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n1)!!.messages.first().timestamp
        Thread.sleep(50)
        val sentAt2 = System.currentTimeMillis()
        val intent2 = push("chat-multi-1", sentAt2, 2)
        PushArrivalReceiver().onReceive(app, intent2)
        val n2 = shadowOf(manager).getNotification(InstantPush.notificationId("chat-multi-1"))!!
        val messages = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n2)!!.messages
        assertEquals(2, messages.size)
        assertEquals(t1, messages.first().timestamp)
    }

    @Test
    fun `a late admin note shows when it was sent`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result("Build is done", "status", "c-12", "ok") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("user_id", OWNER)
                    putString("kind", "admin")
                    putString("e", "1")
                    putString("n", "5")
                    putString("ct", "QUJD")
                    putLong("google.sent_time", yesterday)
                }
            )
        }
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification("admin:status", 1)!!
        near(yesterday, n.`when`, "admin.when")
    }
}
