package com.esd.sis

import android.Manifest
import android.app.ActivityManager
import android.app.Application
import android.app.KeyguardManager
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.ResolveInfo
import android.os.Bundle
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

private const val OWNER = "0f0e0d0c-0b0a-4908-8706-050403020100"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AdminNoteDrawTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val asked = mutableListOf<Triple<Int, Long, String>>()

    private fun setImportance(importance: Int) {
        val am = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        shadowOf(am).setProcesses(
            listOf(
                ActivityManager.RunningAppProcessInfo().apply {
                    processName = app.packageName
                    pid = android.os.Process.myPid()
                    this.importance = importance
                },
            ),
        )
    }

    @Before
    fun setUp() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(manager).setNotificationsEnabled(true)
        setImportance(ActivityManager.RunningAppProcessInfo.IMPORTANCE_CACHED)
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER).commit()
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
        // A launcher activity, so the tap's launch intent exists (as on a phone).
        for (category in listOf(Intent.CATEGORY_INFO, Intent.CATEGORY_LAUNCHER)) {
            val launch = Intent(Intent.ACTION_MAIN).addCategory(category).setPackage(app.packageName)
            val info = ResolveInfo().apply {
                activityInfo = ActivityInfo().apply {
                    packageName = app.packageName
                    name = "com.esd.sis.MainActivity"
                }
            }
            shadowOf(app.packageManager).addResolveInfoForIntent(launch, info)
        }
    }

    @After
    fun tearDown() {
        AdminNotePeek.override = null
    }

    private fun extras(user: String = OWNER, e: String = "1", n: String = "5", ct: String? = "QUJD", kind: String? = "admin") =
        Bundle().apply {
            putString("user_id", user)
            if (kind != null) putString("kind", kind)
            putString("e", e)
            putString("n", n)
            if (ct != null) putString("ct", ct)
        }

    private fun peekGood() {
        AdminNotePeek.override = { e, n, ct ->
            asked.add(Triple(e, n, ct))
            AdminNotePeek.Result("Build is done", "status", "c-12", "ok")
        }
    }

    private fun text(n: Notification, key: String) = n.extras.getCharSequence(key)?.toString()

    @Test
    fun `owner draws a private notification with a generic public version`() {
        peekGood()
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        val notif = shadowOf(manager).getNotification("admin:status", 1)
        assertNotNull(notif)
        assertEquals(Notification.VISIBILITY_PRIVATE, notif.visibility)
        val pub = notif.publicVersion
        assertNotNull(pub)
        assertEquals("SIS", text(pub, "android.title"))
        assertEquals("New message", text(pub, "android.text"))
        assertEquals(listOf(Triple(1, 5L, "QUJD")), asked)
        assertEquals("admin", notif.channelId)
    }

    @Test
    fun `owner mismatch draws nothing and asks nothing`() {
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras(user = "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d")))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
        assertTrue(asked.isEmpty())
        assertNull(manager.getNotificationChannel("admin"))
    }

    @Test
    fun `the channel is created only at the first draw`() {
        assertNull(manager.getNotificationChannel("admin"))
        peekGood()
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        assertNotNull(manager.getNotificationChannel("admin"))
    }

    @Test
    fun `a seen e-n is dropped, a higher n is drawn`() {
        AdminNotePeek.markSeen(app, 1, 5)
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras()))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
        assertTrue(asked.isEmpty())

        assertTrue(AdminNoteNotifier.handle(app, extras(n = "6")))
        assertEquals(1, shadowOf(manager).allNotifications.size)
    }

    @Test
    fun `alreadySeen compares epoch first and never goes down`() {
        assertFalse(AdminNotePeek.alreadySeen(app, 2, 10))
        AdminNotePeek.markSeen(app, 2, 10)
        assertTrue(AdminNotePeek.alreadySeen(app, 2, 10))
        assertTrue(AdminNotePeek.alreadySeen(app, 2, 9))
        assertFalse(AdminNotePeek.alreadySeen(app, 2, 11))
        assertTrue(AdminNotePeek.alreadySeen(app, 1, 999))
        assertFalse(AdminNotePeek.alreadySeen(app, 3, 1))
        AdminNotePeek.markSeen(app, 2, 5)
        assertTrue(AdminNotePeek.alreadySeen(app, 2, 10))
    }

    @Test
    fun `the private line is never at rest`() {
        peekGood()
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        val all = prefs.all.entries.joinToString("\n") { "${it.key}=${it.value}" }
        assertFalse(all, all.contains("Build is done"))
        assertFalse(all, all.contains("c-12"))
    }

    @Test
    fun `a missing or other kind draws nothing and asks nothing`() {
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras(kind = null)))
        assertFalse(AdminNoteNotifier.handle(app, extras(kind = "reaction")))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `an empty user id draws nothing even when the stored owner is empty`() {
        prefs.edit().putString("flutter.sis.push_inbox_owner", "").commit()
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras(user = "")))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
        assertTrue(asked.isEmpty())
    }

    @Test
    fun `notifications turned off draw nothing`() {
        shadowOf(manager).setNotificationsEnabled(false)
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras()))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
    }

    @Test
    fun `a generic draw after a failed peek does not raise the seen mark`() {
        AdminNotePeek.override = { e, n, ct -> AdminNotePeek.Result(null, null, null, "no_open") }
        val r = AdminNoteNotifier.handle(app, extras())
        assertTrue(r)
        assertEquals(1, shadowOf(manager).allNotifications.size)
        assertFalse(AdminNotePeek.alreadySeen(app, 1, 5))
    }

    @Test
    fun `a draw without ct does not raise the seen mark`() {
        peekGood()
        AdminNoteNotifier.handle(app, extras(ct = null))
        assertEquals(1, shadowOf(manager).allNotifications.size)
        assertTrue(asked.isEmpty())
        assertFalse(AdminNotePeek.alreadySeen(app, 1, 5))
    }

    @Test
    fun `an opened note raises the seen mark`() {
        peekGood()
        AdminNoteNotifier.handle(app, extras())
        assertTrue(AdminNotePeek.alreadySeen(app, 1, 5))
    }

    @Test
    @Config(sdk = [34], qualifiers = "tr")
    fun `on a Turkish phone an opened note still has English words`() {
        peekGood()
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        val n = shadowOf(manager).allNotifications.single()
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("SIS", text(n.publicVersion, "android.title"))
        assertEquals("New message", text(n.publicVersion, "android.text"))
    }

    @Test
    @Config(sdk = [34], qualifiers = "tr")
    fun `on a Turkish phone the generic body is English`() {
        AdminNotePeek.override = { e, n, ct -> AdminNotePeek.Result(null, null, null, "no_open") }
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        val n = shadowOf(manager).allNotifications.single()
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("You have a new message", text(n, "android.text"))
        assertEquals("New message", text(n.publicVersion, "android.text"))
    }

    @Test
    fun `the app in front draws nothing`() {
        setImportance(ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND)
        peekGood()
        assertFalse(AdminNoteNotifier.handle(app, extras()))
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
    }
}
