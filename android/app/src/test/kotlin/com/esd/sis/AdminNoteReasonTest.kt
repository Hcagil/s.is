package com.esd.sis

import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.test.core.app.ApplicationProvider
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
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
class AdminNoteReasonTest {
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
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", OWNER_ID).commit()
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

    private fun extras(user: String = OWNER_ID, e: String = "1", n: String = "5", ct: String? = "QUJD", kind: String? = "admin") =
        Bundle().apply {
            putString("user_id", user)
            if (kind != null) putString("kind", kind)
            putString("e", e)
            putString("n", n)
            if (ct != null) putString("ct", ct)
        }

    @Test
    fun `each failure code writes peek in prefs`() {
        val codes = listOf(
            "no_keys", "not_pinned", "old_epoch", "bad_ct", "no_open",
            "bad_json", "unknown_kind", "bad_time", "no_args", "timeout",
            "main_thread", "other:IllegalStateException"
        )
        codes.forEachIndexed { i, code ->
            AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, code) }
            val n = (10 + i).toString()
            val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras(n = n)) }
            PushArrivalReceiver().onReceive(app, intent)
            val key = "flutter.sis.push_arrival.admin:1:$n"
            val value = prefs.getString(key, null)
            assertTrue("code=$code, key=$key, value=$value", value != null && value.endsWith(",n,peek=$code"))
        }
    }

    @Test
    fun `no ct writes peek=no_ct`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras(ct = null)) }
        PushArrivalReceiver().onReceive(app, intent)
        val value = prefs.getString("flutter.sis.push_arrival.admin:1:5", null)
        assertTrue(value != null && value.endsWith(",n,peek=no_ct"))
    }

    @Test
    fun `opened note writes no peek and no private data in prefs`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result("Build is done", "status", "c-12", "ok") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras()) }
        PushArrivalReceiver().onReceive(app, intent)
        val key = "flutter.sis.push_arrival.admin:1:5"
        val value = prefs.getString(key, null)
        assertTrue(value != null && value.endsWith(",n") && !value.contains("peek="))
        prefs.all.entries.forEach { entry ->
            assertFalse(entry.value.toString().contains("Build is done"))
            assertFalse(entry.value.toString().contains("c-12"))
            assertFalse(entry.value.toString().contains("QUJD"))
        }
    }

    @Test
    fun `not opened note leaves no private data in prefs`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras()) }
        PushArrivalReceiver().onReceive(app, intent)
        prefs.all.entries.forEach { entry ->
            assertFalse(entry.value.toString().contains("QUJD"))
        }
    }

    @Test
    fun `handle with not opened result returns fail reason`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        AdminNoteNotifier.handle(app, extras())
        val first = AdminNoteNotifier.takeFailReason()
        val second = AdminNoteNotifier.takeFailReason()
        assertEquals("no_open", first)
        assertNull(second)
    }

    @Test
    fun `failed then opened push clears fail reason`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        PushArrivalReceiver().onReceive(app, Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras(n = "5")) })
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result("Done", "status", "c-12", "ok") }
        PushArrivalReceiver().onReceive(app, Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras(n = "6")) })
        val key = "flutter.sis.push_arrival.admin:1:6"
        val value = prefs.getString(key, null)
        assertTrue(value != null && value.endsWith(",n") && !value.contains("peek="))
        assertNull(AdminNoteNotifier.takeFailReason())
    }

    @Test
    fun `owner mismatch writes no peek`() {
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(extras(user = "1a2b3c4d-5e6f-4a1b-8c2d-3e4f5a6b7c8d"))
        }
        PushArrivalReceiver().onReceive(app, intent)
        prefs.all.entries.forEach { entry ->
            assertFalse(entry.value.toString().contains("peek="))
        }
    }

    @Test
    fun `notifications off writes no peek`() {
        shadowOf(manager).setNotificationsEnabled(false)
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras()) }
        PushArrivalReceiver().onReceive(app, intent)
        prefs.all.entries.forEach { entry ->
            assertFalse(entry.value.toString().contains("peek="))
        }
    }

    @Test
    fun `app in foreground writes no peek`() {
        setImportance(ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND)
        AdminNotePeek.override = { _, _, _ -> AdminNotePeek.Result(null, null, null, "no_open") }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply { putExtras(extras()) }
        PushArrivalReceiver().onReceive(app, intent)
        prefs.all.entries.forEach { entry ->
            assertFalse(entry.value.toString().contains("peek="))
        }
    }

    @Test
    fun `sign out during a draw that fails leaves no note`() {
        AdminNotePeek.override = { e, n, ct ->
            prefs.edit().apply {
                prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") }
                    .forEach { remove(it) }
                remove("flutter.sis.push_inbox_owner")
                commit()
            }
            AdminNotePeek.Result(null, null, null, "no_open")
        }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(extras())
        }
        PushArrivalReceiver().onReceive(app, intent)
        assertEquals(
            emptyList<String>(),
            prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") }
        )
    }

    @Test
    fun `sign out during a draw that opens leaves no note`() {
        AdminNotePeek.override = { e, n, ct ->
            prefs.edit().apply {
                prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") }
                    .forEach { remove(it) }
                remove("flutter.sis.push_inbox_owner")
                commit()
            }
            AdminNotePeek.Result("Build is done", "status", "c-12", "ok")
        }
        val intent = Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(extras())
        }
        PushArrivalReceiver().onReceive(app, intent)
        assertEquals(
            emptyList<String>(),
            prefs.all.keys.filter { it.startsWith("flutter.sis.push_arrival.admin:") }
        )
    }
}
