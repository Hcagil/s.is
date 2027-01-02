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
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.json.JSONObject
import java.io.File

/**
 * Contract: a GROUP push (payload "group_full") with NO usable ticket
 * (no action_token, OR action_token "", OR no action_url, OR action_url "http://project.example/x")
 * gets:
 *  - no action at all when the stored list is missing, is ["*","other"], or is "not json"
 *  - exactly one action "Reply" that opens EncryptedReplyActivity (activity PendingIntent)
 *    when its own chat id is listed.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PrivateListNoTicketTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var seq = 0
    private val payloads = JSONObject(File("../../test/fixtures/push/android_data_payloads.json").readText())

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
    }

    private fun draw(chat: String, token: String?, url: String?): Notification {
        val b = Bundle().apply {
            val obj = payloads.getJSONObject("group_full")
            for (key in obj.keys()) {
                if (key != "sent_at") putString(key, obj.getString(key))
            }
            putString("conversation_id", chat)
            putString("user_id", "member-a")
            putString("message_id", "00000000-0000-4000-8000-%012d".format(++seq))
            token?.let { putString("action_token", it) }
            url?.let { putString("action_url", it) }
            putString("google.original_priority", "normal")
            putString("google.delivered_priority", "normal")
        }
        PushArrivalReceiver().onReceive(app, Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(b) })
        return shadowOf(manager).getNotification(InstantPush.notificationId(chat))!!
    }

    private fun list(vararg ids: String) {
        prefs.edit().putString(PRIVATE_CHATS_KEY, org.json.JSONArray(ids.toList()).toString()).commit()
    }

    private fun lockedReplyTarget(n: Notification): String? {
        val reply = n.actions.single { it.title.toString() == "Reply" }
        val pi = shadowOf(reply.actionIntent)
        check(pi.isActivityIntent) { "Reply must be an activity PendingIntent" }
        return pi.savedIntent.component?.className
    }

    private val good = fixtureActionToken("mark_read", "reply")
    private val url = "https://project.example/functions/v1/notification-action"
    private val noTickets = listOf<Pair<String?, String?>>(null to url, "" to url, good to null, good to "http://project.example/x")

    private fun eachNoTicket(prefix: String, before: (String) -> Unit = {}, check: (Notification, String) -> Unit) {
        noTickets.forEachIndexed { i, (token, link) ->
            val chat = "$prefix-$i"
            manager.cancelAll()
            InstantPush.resetPacing()
            before(chat)
            check(draw(chat, token, link), "token=$token url=$link")
        }
    }

    @Test
    fun `no ticket, missing list, no button`() {
        prefs.edit().remove(PRIVATE_CHATS_KEY).commit()
        eachNoTicket("missing") { n, msg ->
            assertTrue(msg, n.actions.isNullOrEmpty())
        }
    }

    @Test
    fun `no ticket, incomplete list, no button`() {
        list("*", "other")
        eachNoTicket("incomplete") { n, msg ->
            assertTrue(msg, n.actions.isNullOrEmpty())
        }
    }

    @Test
    fun `no ticket, unreadable list, no button`() {
        prefs.edit().putString(PRIVATE_CHATS_KEY, "not json").commit()
        eachNoTicket("badjson") { n, msg ->
            assertTrue(msg, n.actions.isNullOrEmpty())
        }
    }

    @Test
    fun `no ticket, own id listed, private Reply`() {
        eachNoTicket("ownlisted", { list(it) }) { n, msg ->
            assertEquals(msg, listOf("Reply"), n.actions.orEmpty().map { it.title.toString() })
            assertEquals(msg, EncryptedReplyActivity::class.java.name, lockedReplyTarget(n))
        }
    }

    @Test
    fun `no ticket, own id in an incomplete list, private Reply`() {
        eachNoTicket("ownlistedstar", { list("*", it) }) { n, msg ->
            assertEquals(msg, listOf("Reply"), n.actions.orEmpty().map { it.title.toString() })
            assertEquals(msg, EncryptedReplyActivity::class.java.name, lockedReplyTarget(n))
        }
    }
}
