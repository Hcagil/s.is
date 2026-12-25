package com.esd.sis

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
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

private const val OWNER_SW = "0f0e0d0c-0b0a-4908-8706-050403020100"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AdminNoteOwnerTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager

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
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(manager).setNotificationsEnabled(true)
        setImportance(ActivityManager.RunningAppProcessInfo.IMPORTANCE_CACHED)
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER_SW).commit()
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
        for (category in listOf(Intent.CATEGORY_INFO, Intent.CATEGORY_LAUNCHER)) {
            val launch = Intent(Intent.ACTION_MAIN).addCategory(category).setPackage(app.packageName)
            val info = android.content.pm.ResolveInfo().apply {
                activityInfo = android.content.pm.ActivityInfo().apply {
                    packageName = app.packageName
                    name = "com.esd.sis.MainActivity"
                }
            }
            shadowOf(app.packageManager).addResolveInfoForIntent(launch, info)
        }
        AdminNoteNotifier.takeFailReason()
    }

    @After
    fun tearDown() {
        AdminNotePeek.override = null
    }

    private fun extras(user: String = OWNER_SW, e: String = "1", n: String = "5", ct: String? = "QUJD", kind: String? = "admin") =
        Bundle().apply {
            putString("user_id", user)
            if (kind != null) putString("kind", kind)
            putString("e", e)
            putString("n", n)
            if (ct != null) putString("ct", ct)
        }

    private fun signOut() {
        val ed = prefs.edit()
        prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") }.forEach { ed.remove(it) }
        ed.remove("flutter.sis.push_inbox_owner")
        ed.commit()
    }

    private fun otherSignsIn() {
        prefs.edit().putString("flutter.sis.push_inbox_owner", "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d").commit()
    }

    private val opened = AdminNotePeek.Result("Build is done", "status", "c-12", "ok")
    private val failed = AdminNotePeek.Result(null, null, null, "no_open")

    private fun receive() {
        PushArrivalReceiver().onReceive(app, Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras()) })
    }

    private fun run(result: AdminNotePeek.Result, during: () -> Unit) {
        AdminNotePeek.override = { _, _, _ -> during(); result }
        receive()
    }

    private fun assertNothing() {
        assertTrue(shadowOf(manager).allNotifications.isEmpty())
        assertEquals(emptyList<String>(), prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") })
    }

    @Test
    fun `sign out while opening note`() {
        run(opened) { signOut() }
        assertNothing()
    }

    @Test
    fun `sign out while failing note`() {
        run(failed) { signOut() }
        assertNothing()
    }

    @Test
    fun `other member signs in while opening note`() {
        run(opened) { otherSignsIn() }
        assertNothing()
    }

    @Test
    fun `other member signs in while failing note`() {
        run(failed) { otherSignsIn() }
        assertNothing()
    }

    @Test
    fun `placeholder carries no code during draw`() {
        var seen: String? = null
        run(failed) {
            seen = prefs.getString("flutter.sis.push_arrival.admin:1:5", null)
            otherSignsIn()
        }
        assertTrue("$seen", seen != null && !seen!!.contains("peek="))
        assertNothing()
    }

    @Test
    fun `no change opened posted once`() {
        var calls = 0
        run(opened) { calls++ }
        assertEquals(1, calls)
        assertEquals(1, shadowOf(manager).allNotifications.size)
        val note = prefs.getString("flutter.sis.push_arrival.admin:1:5", null)
        assertTrue(note != null && note!!.endsWith(",n"))
    }

    @Test
    fun `no change failed posted once`() {
        run(failed) {}
        assertEquals(1, shadowOf(manager).allNotifications.size)
        val note = prefs.getString("flutter.sis.push_arrival.admin:1:5", null)
        assertTrue(note != null && note!!.endsWith(",n,peek=no_open"))
    }
}
