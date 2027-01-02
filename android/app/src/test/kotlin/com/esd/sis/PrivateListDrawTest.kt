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
 * Contract: the marked (private) chat ids, a JSON array string the app writes.
 */
internal const val PRIVATE_CHATS_KEY = "flutter.sis.private_chats"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PrivateListDrawTest {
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

    private fun titles(n: Notification) = n.actions.orEmpty().map { it.title.toString() }

    private fun broadcasts(n: Notification) =
        n.actions.orEmpty().filter { shadowOf(it.actionIntent).isBroadcastIntent }.map { it.title.toString() }

    private fun lockedReplyTarget(n: Notification): String? {
        val reply = n.actions.single { it.title.toString() == "Reply" }
        val pi = shadowOf(reply.actionIntent)
        check(pi.isActivityIntent) { "Reply must be an activity PendingIntent" }
        return pi.savedIntent.component?.className
    }

    /** Helper for tests expecting a plain Reply (broadcast only). */
    private fun assertPlain(n: Notification) {
        assertEquals(listOf("Mark as read", "Reply"), titles(n))
        assertEquals(listOf("Mark as read", "Reply"), broadcasts(n))
    }

    /** Helper for tests expecting a private Reply (activity). */
    private fun assertPrivate(n: Notification) {
        assertEquals(listOf("Mark as read", "Reply"), titles(n))
        assertEquals(listOf("Mark as read"), broadcasts(n))
        assertEquals(EncryptedReplyActivity::class.java.name, lockedReplyTarget(n))
    }

    @Test
    fun `listed one to one chat, TOK gives private Reply`() {
        list("c-pl-1")
        val n = draw("direct_full", "c-pl-1", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `two ids listed one to one gives private Reply`() {
        list("x", "c-pl-2")
        val n = draw("direct_full", "c-pl-2", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `listed group chat, TOK gives private Reply`() {
        list("c-pl-3")
        val n = draw("group_full", "c-pl-3", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `unreadable list, putString(KEY,"not json") gives private Reply`() {
        prefs.edit().putString(PRIVATE_CHATS_KEY, "not json").commit()
        val n = draw("direct_full", "c-pl-4", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `unreadable list, putString(KEY,"{}") gives private Reply`() {
        prefs.edit().putString(PRIVATE_CHATS_KEY, "{}").commit()
        val n = draw("direct_full", "c-pl-5", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `unreadable list, wrong pref type gives private Reply`() {
        prefs.edit().putInt(PRIVATE_CHATS_KEY, 7).commit()
        val n = draw("direct_full", "c-pl-6", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `control - listed other, direct_full, TOK gives plain Reply`() {
        list("other")
        val n = draw("direct_full", "c-pl-7", fixtureActionToken("mark_read", "reply"))
        assertPlain(n)
    }

    @Test
    fun `control - listed other, group_full, TOK gives plain Reply`() {
        list("other")
        val n = draw("group_full", "c-pl-8", fixtureActionToken("mark_read", "reply"))
        assertPlain(n)
    }

    @Test
    fun `unreadable list, group_full, TOK gives private Reply`() {
        prefs.edit().putString(PRIVATE_CHATS_KEY, "not json").commit()
        val n = draw("group_full", "c-pl-9", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `control - list empty, direct_full, TOK gives plain Reply`() {
        list()
        val n = draw("direct_full", "c-pl-10", fixtureActionToken("mark_read", "reply"))
        assertPlain(n)
    }

    @Test
    fun `missing list, direct_full, TOK gives private Reply`() {
        prefs.edit().remove(PRIVATE_CHATS_KEY).commit()
        assertTrue(!prefs.contains(PRIVATE_CHATS_KEY))
        val n = draw("direct_full", "c-pl-20", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `missing list, group_full, TOK gives private Reply`() {
        prefs.edit().remove(PRIVATE_CHATS_KEY).commit()
        assertTrue(!prefs.contains(PRIVATE_CHATS_KEY))
        val n = draw("group_full", "c-pl-21", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `incomplete list, direct_full, TOK gives private Reply`() {
        list("*", "other")
        val n = draw("direct_full", "c-pl-22", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `incomplete list, group_full, TOK gives private Reply`() {
        list("*", "other")
        val n = draw("group_full", "c-pl-23", fixtureActionToken("mark_read", "reply"))
        assertPrivate(n)
    }

    @Test
    fun `control - listed other, direct_full, READONLY gives private Reply`() {
        list("other")
        val n = draw("direct_full", "c-pl-11", fixtureActionToken("mark_read"))
        assertPrivate(n)
    }

    @Test
    fun `control - listed c-pl-12, direct_full, READONLY gives private Reply`() {
        list("c-pl-12")
        val n = draw("direct_full", "c-pl-12", fixtureActionToken("mark_read"))
        assertPrivate(n)
    }
}
