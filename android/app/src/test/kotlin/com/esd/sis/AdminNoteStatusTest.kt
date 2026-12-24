package com.esd.sis

import android.Manifest
import android.app.ActivityManager
import android.app.Application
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
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

private const val OWNER_ID = "0f0e0d0c-0b0a-4908-8706-050403020100"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AdminNoteStatusTest {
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
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER_ID).commit()
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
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

    private fun extras(user: String = OWNER_ID, e: String = "1", n: String = "5", ct: String? = "QUJD", kind: String? = "admin") =
        Bundle().apply {
            putString("user_id", user)
            if (kind != null) putString("kind", kind)
            putString("e", e)
            putString("n", n)
            if (ct != null) putString("ct", ct)
        }

    private fun text(n: Notification, key: String) = n.extras.getCharSequence(key)?.toString()

    private fun draw(line: String?, kind: String?, reason: String = "ok", q: String = "QUJD"): Notification {
        AdminNotePeek.override = { e, n, ct ->
            asked.add(Triple(e, n, ct))
            AdminNotePeek.Result(line, kind, "c-12", reason)
        }
        assertTrue(AdminNoteNotifier.handle(app, extras(ct = q)))
        return shadowOf(manager).allNotifications.single()
    }

    @Test
    fun `kind status title Status update and text Build is done`() {
        val n = draw("Build is done", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Build is done", text(n, "android.text"))
    }

    @Test
    @Config(sdk = [34], qualifiers = "tr")
    fun `kind status on Turkish phone title Status update`() {
        val n = draw("Build is done", "status")
        assertEquals("Status update", text(n, "android.title"))
    }

    @Test
    fun `line with prefix Status update Build is done`() {
        val n = draw("Status update: Build is done", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Build is done", text(n, "android.text"))
    }

    @Test
    fun `line with prefix in middle Build is done Status update later`() {
        val n = draw("Build is done. Status update: later", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Build is done. Status update: later", text(n, "android.text"))
    }

    @Test
    fun `lower case prefix is left as it is`() {
        val n1 = draw("status update: build", "status")
        assertEquals("Status update", text(n1, "android.title"))
        assertEquals("status update: build", text(n1, "android.text"))
    }

    @Test
    fun `upper case prefix is left as it is`() {
        val n2 = draw("STATUS UPDATE: build", "status")
        assertEquals("Status update", text(n2, "android.title"))
        assertEquals("STATUS UPDATE: build", text(n2, "android.text"))
    }

    @Test
    fun `line only prefix Status update`() {
        val n = draw("Status update:", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Status update:", text(n, "android.text"))
    }

    @Test
    fun `unknown kind weird title Admin Panels and unchanged text`() {
        val n = draw("Status update: Build is done", "weird")
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("Status update: Build is done", text(n, "android.text"))
    }

    @Test
    fun `not opened title Admin Panels and text You have a new message`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val n = draw(null, null, "no_open", "QUJD")
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("You have a new message", text(n, "android.text"))
    }

    @Test
    fun `not opened no ciphertext or reason in extras`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val n = draw(null, null, "no_open", "QUJD")
        for (key in n.extras.keySet()) {
            val v = n.extras.get(key).toString()
            assertFalse(v.contains("QUJD"))
            assertFalse(v.contains("no_open"))
        }
        val pub = n.publicVersion
        for (key in pub.extras.keySet()) {
            val v = pub.extras.get(key).toString()
            assertFalse(v.contains("QUJD"))
            assertFalse(v.contains("no_open"))
        }
    }

    @Test
    fun `opened status note public version has SIS and New message`() {
        val n = draw("Build is done", "status")
        val pub = n.publicVersion
        assertEquals("SIS", text(pub, "android.title"))
        assertEquals("New message", text(pub, "android.text"))
        for (key in pub.extras.keySet()) {
            val v = pub.extras.get(key).toString()
            assertFalse(v.contains("Build is done"))
            assertFalse(v.contains("Status update"))
        }
    }

    @Test
    fun `blanks at both ends of the line are not shown`() {
        val n = draw("  Build is done  ", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Build is done", text(n, "android.text"))
    }

    @Test
    fun `blanks before the prefix do not keep it`() {
        val n = draw("  Status update: Build is done", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Build is done", text(n, "android.text"))
    }

    @Test
    fun `the generic title prefix is not shown twice`() {
        val n = draw("Admin Panels: X", "weird")
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("X", text(n, "android.text"))
    }

    @Test
    fun `the title words later in the line stay`() {
        val n = draw("Note from Admin Panels: X", "weird")
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("Note from Admin Panels: X", text(n, "android.text"))
    }

    @Test
    fun `a line that is only the generic prefix keeps its text`() {
        val n = draw("Admin Panels:", "weird")
        assertEquals("Admin Panels", text(n, "android.title"))
        assertEquals("Admin Panels:", text(n, "android.text"))
    }

    @Test
    fun `a prefix with blanks around it keeps its text without blanks`() {
        val n = draw("  Status update:  ", "status")
        assertEquals("Status update", text(n, "android.title"))
        assertEquals("Status update:", text(n, "android.text"))
    }
}
