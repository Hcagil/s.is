package com.esd.sis

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import kotlin.math.abs
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationReadTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
    private val OWNER = "0f0e0d0c-0b0a-4908-8706-050403020100"

    private val hours = 3600000L
    private val now = System.currentTimeMillis()
    private val yesterday = now - 22 * hours
    private val older = now - 30 * hours

    private var seq = 0

    private val file = java.io.File(app.filesDir, "chat_list.json")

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
        if (file.exists()) file.delete()
    }

    @After
    fun tearDown() {
        PeekRunner.override = null
        AdminNotePeek.override = null
        if (file.exists()) file.delete()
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

    private fun posted(chat: String): android.app.Notification? =
        shadowOf(manager).getNotification(InstantPush.notificationId(chat))

    private fun arrives(chat: String, sentAt: Long?, google: Long? = null): android.app.Notification? {
        PushArrivalReceiver().onReceive(app, push(chat, sentAt?.toString(), google))
        return posted(chat)
    }

    private fun near(expected: Long, actual: Long, what: String) {
        assertTrue(
            "$what: off by ${(actual - expected) / 60000} min",
            abs(actual - expected) <= 5000
        )
    }

    private fun saved(chat: String, readAt: String?, owner: String = OWNER) {
        val json = StringBuilder()
        json.append("""{"v":1,"owner":"$owner","list":[{"id":"$chat"""")
        if (readAt != null) json.append(""","readAt":$readAt""")
        json.append("}]}")
        file.writeText(json.toString())
    }

    @Test
    fun `the newest read message again shows nothing`() {
        saved("read-1", yesterday.toString())
        assertNull(arrives("read-1", yesterday))
    }

    @Test
    fun `an older read message again shows nothing`() {
        saved("read-2", yesterday.toString())
        assertNull(arrives("read-2", yesterday - hours))
    }

    @Test
    fun `a message after the last read one shows, with its send time`() {
        saved("read-3", yesterday.toString())
        val n = arrives("read-3", yesterday + hours)!!
        near(yesterday + hours, n.`when`, "when")
    }

    @Test
    fun `a chat with something unread or an old file without the time shows`() {
        saved("read-4", null)
        val n = arrives("read-4", yesterday)!!
        near(yesterday, n.`when`, "when")
    }

    @Test
    fun `no file, as after a sign-out - shows`() {
        if (file.exists()) file.delete()
        val n = arrives("read-5", yesterday)!!
        near(yesterday, n.`when`, "when")
    }

    @Test
    fun `a broken time in the file shows`() {
        val bads = listOf("\"yesterday\"", "null", "-1", "0", "{}", "[]", "true")
        for ((i, bad) in bads.withIndex()) {
            val chat = "read-bad-$i"
            saved(chat, bad)
            assertNotNull("bad=$bad", arrives(chat, yesterday))
        }
    }

    @Test
    fun `a file that is not JSON shows`() {
        val texts = listOf("", "{", "[]", """{"owner":"$OWNER"}""")
        for ((i, text) in texts.withIndex()) {
            val chat = "read-raw-$i"
            file.writeText(text)
            assertNotNull("text=$text", arrives(chat, yesterday))
        }
    }

    @Test
    fun `the file of another account does not count`() {
        saved("read-6", yesterday.toString(), owner = "someone-else")
        assertNotNull(arrives("read-6", yesterday))
    }

    @Test
    fun `the read time of another chat does not count`() {
        saved("read-other", yesterday.toString())
        assertNotNull(arrives("read-7", yesterday))
    }

    @Test
    fun `an old server without sent_at - not known, so it shows`() {
        saved("read-8", now.toString())
        val n = arrives("read-8", null, yesterday)!!
        near(yesterday, n.`when`, "when")
    }

    @Test
    fun `a read time far in the future silences nothing`() {
        saved("read-9", (now + 24 * 365 * hours).toString())
        assertNotNull(arrives("read-9", now))
    }

    @Test
    fun `a reaction to a read message still shows`() {
        saved("read-10", now.toString())
        val intent = push("read-10", yesterday.toString(), null).apply {
            putExtra("kind", "reaction")
            putExtra("reactor_id", "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d")
            putExtra("google.message_id", "g-read")
            removeExtra("encrypted")
            putExtra("e", "A")
        }
        PushArrivalReceiver().onReceive(app, intent)
        assertNotNull(posted("read-10"))
    }

    @Test
    fun `a read message that ends a burst leaves the summary of the others`() {
        InstantPush.show(
            app,
            push("read-b1", yesterday.toString(), null).extras!!,
            postSummaryNow = false,
            paced = false,
            redraw = false
        )
        assertNull(shadowOf(manager).getNotification(InstantPush.SUMMARY_ID))
        saved("read-b2", yesterday.toString())
        InstantPush.show(
            app,
            push("read-b2", yesterday.toString(), null).extras!!,
            postSummaryNow = true,
            paced = false,
            redraw = false
        )
        assertNull(posted("read-b2"))
        val summary = shadowOf(manager).getNotification(InstantPush.SUMMARY_ID)
        assertNotNull(summary)
    }

    @Test
    fun `a read message alone leaves no summary`() {
        saved("read-11", yesterday.toString())
        arrives("read-11", yesterday)
        assertNull(shadowOf(manager).getNotification(InstantPush.SUMMARY_ID))
    }
}
