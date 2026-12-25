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

private const val OWNER_PEEK = "0f0e0d0c-0b0a-4908-8706-050403020100"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class AdminNotePeekRealTest {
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
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER_PEEK).commit()
        shadowOf(app.getSystemService(Context.KEYGUARD_SERVICE) as android.app.KeyguardManager).setIsDeviceSecure(false)
        InstantPush.resetPacing()
        // launcher activity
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
        // drain previous fail reason
        AdminNoteNotifier.takeFailReason()
    }

    @After
    fun tearDown() {
        AdminNotePeek.override = null
    }

    private fun extras(user: String = OWNER_PEEK, e: String = "1", n: String = "5", ct: String? = "QUJD", kind: String? = "admin") =
        Bundle().apply {
            putString("user_id", user)
            if (kind != null) putString("kind", kind)
            putString("e", e)
            putString("n", n)
            if (ct != null) putString("ct", ct)
        }

    private fun <T> offMain(block: () -> T): T {
        var out: Result<T>? = null
        val t = Thread { out = runCatching(block) }
        t.start()
        t.join(10_000)
        return out!!.getOrThrow()
    }

    @Test
    fun `on the main thread the reason is main_thread`() {
        assertTrue(AdminNoteNotifier.handle(app, extras()))
        assertEquals("main_thread", AdminNoteNotifier.takeFailReason())
    }

    @Test
    fun `an opener that never answers ends as timeout`() {
        val start = System.currentTimeMillis()
        val result = offMain { AdminNoteNotifier.handle(app, extras()) }
        val elapsed = System.currentTimeMillis() - start
        assertTrue(result)
        assertEquals("timeout", AdminNoteNotifier.takeFailReason())
        assertTrue("elapsed $elapsed", elapsed < 6000)
    }
}
