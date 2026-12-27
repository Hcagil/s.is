package com.esd.sis

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertNull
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
class NotificationSentAtTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
    private val OWNER = "0f0e0d0c-0b0a-4908-8706-050403020100"

    private val hours = 3600000L
    private val now = System.currentTimeMillis()
    private val yesterday = now - 22 * hours
    private val older = now - 30 * hours

    private var seq = 0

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

    private fun push(chat: String, sentAt: String?, google: Long?): Intent {
        return Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("message_id", "00000000-0000-4000-8000-%012d".format(++seq))
                    putString("conversation_id", chat)
                    putString("title", "Ann Sender")
                    putString("body", "placeholder")
                    putString("user_id", OWNER)
                    putString("encrypted", "true")
                    putString("google.original_priority", "high")
                    putString("google.delivered_priority", "high")
                    sentAt?.let { putString("sent_at", it) }
                    google?.let { putLong("google.sent_time", it) }
                }
            )
        }
    }

    private fun shown(chat: String, sentAt: String?, google: Long?): Long {
        PushArrivalReceiver().onReceive(app, push(chat, sentAt, google))
        return shadowOf(manager).getNotification(InstantPush.notificationId(chat))!!.`when`
    }

    private fun near(expected: Long, actual: Long, what: String) {
        assertTrue(
            "$what: off by ${(actual - expected) / 60000} min",
            abs(actual - expected) <= 5000
        )
    }

    @Test
    fun `sent_at wins over the time of Firebase`() {
        val result = shown("chat-1", older.toString(), yesterday)
        near(older, result, "sent_at wins")
    }

    @Test
    fun `an old server without sent_at - the time of Firebase`() {
        val result = shown("chat-2", null, yesterday)
        near(yesterday, result, "firebase time")
    }

    @Test
    fun `no time at all - now`() {
        val result = shown("chat-3", null, null)
        near(System.currentTimeMillis(), result, "now")
    }

    @Test
    fun `a time in the future - now`() {
        val future = now + 48 * hours
        val result = shown("chat-4", future.toString(), yesterday)
        near(System.currentTimeMillis(), result, "future sent_at")
    }

    @Test
    fun `a Firebase time in the future - now`() {
        val future = now + 48 * hours
        val result = shown("chat-5", null, future)
        near(System.currentTimeMillis(), result, "future firebase")
    }

    @Test
    fun `zero, minus, empty and nonsense fall back to the time of Firebase`() {
        val bads = listOf("0", "-5", "", "yesterday", "12.5e3x")
        for ((i, bad) in bads.withIndex()) {
            val chat = "c-bad-$i"
            val result = shown(chat, bad, yesterday)
            near(yesterday, result, "sent_at=<$bad>")
        }
    }

    @Test
    fun `seconds instead of milliseconds never show 1970`() {
        val sentAtSeconds = (yesterday / 1000).toString()
        val result = shown("chat-6", sentAtSeconds, yesterday)
        near(yesterday, result, "seconds")
    }

    @Test
    fun `a phone in another time zone shows the same moment`() {
        val old = java.util.TimeZone.getDefault()
        try {
            for (zone in listOf("America/Los_Angeles", "Asia/Tokyo")) {
                java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone(zone))
                val result = shown("c-$zone", yesterday.toString(), null)
                near(yesterday, result, zone)
            }
        } finally {
            java.util.TimeZone.setDefault(old)
        }
    }

    @Test
    fun `an older message that arrives last does not turn the clock back`() {
        PushArrivalReceiver().onReceive(app, push("chat-7", yesterday.toString(), null))
        PushArrivalReceiver().onReceive(app, push("chat-7", older.toString(), null))
        val n = shadowOf(manager).getNotification(InstantPush.notificationId("chat-7"))!!
        val summary = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        near(yesterday, n.`when`, "chat")
        near(yesterday, summary.`when`, "summary")
    }

    @Test
    fun `the summary of two chats shows the newest message`() {
        PushArrivalReceiver().onReceive(app, push("chat-a", yesterday.toString(), null))
        PushArrivalReceiver().onReceive(app, push("chat-b", older.toString(), null))
        val summary = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        near(yesterday, summary.`when`, "summary")
    }

    @Test
    fun `answering one chat keeps the summary's time for the chat that still waits`() {
        PushArrivalReceiver().onReceive(app, push("chat-c", yesterday.toString(), null))
        PushArrivalReceiver().onReceive(app, push("chat-d", System.currentTimeMillis().toString(), null))
        NotificationActionReceiver().afterAction(app, "chat-d", false, null, true)
        val summary = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)!!
        near(yesterday, summary.`when`, "summary")
    }

    @Test
    fun `a reply that was not sent keeps the time of the message`() {
        PushArrivalReceiver().onReceive(app, push("chat-8", yesterday.toString(), null))
        NotificationActionReceiver().afterAction(app, "chat-8", true, "ok", false)
        val posted = shadowOf(manager).getNotification(InstantPush.notificationId("chat-8"))!!
        near(yesterday, posted.`when`, "not sent")
    }

    @Test
    fun `a reply that was sent shows now`() {
        PushArrivalReceiver().onReceive(app, push("chat-9", yesterday.toString(), null))
        NotificationActionReceiver().afterAction(app, "chat-9", true, "ok", true)
        val posted = shadowOf(manager).getNotification(InstantPush.notificationId("chat-9"))!!
        near(System.currentTimeMillis(), posted.`when`, "sent")
    }

    @Test
    fun `an admin note with a future time shows now`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result("Build is done", "status", "c-12", "ok") }
        val future = now + 48 * hours
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("user_id", OWNER)
                    putString("kind", "admin")
                    putString("e", "1")
                    putString("n", "5")
                    putString("ct", "QUJD")
                    putLong("google.sent_time", future)
                }
            )
        }
        PushArrivalReceiver().onReceive(app, intent)
        val n = shadowOf(manager).getNotification("admin:status", 1)!!
        near(System.currentTimeMillis(), n.`when`, "admin future")
    }

    @Test
    fun `the same admin note again posts nothing`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result("Build is done", "status", "c-12", "ok") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("user_id", OWNER)
                    putString("kind", "admin")
                    putString("e", "1")
                    putString("n", "5")
                    putString("ct", "QUJD")
                    putLong("google.sent_time", now)
                }
            )
        }
        PushArrivalReceiver().onReceive(app, intent)
        org.junit.Assert.assertNotNull(shadowOf(manager).getNotification("admin:status", 1))
        manager.cancelAll()
        PushArrivalReceiver().onReceive(app, intent)
        assertNull(shadowOf(manager).getNotification("admin:status", 1))
    }
}
