// android/app/src/test/kotlin/com/esd/sis/StorePageTest.kt
package com.esd.sis

import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.IntentFilter
import androidx.test.core.app.ApplicationProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class StorePageTest {

    private val app: Application = ApplicationProvider.getApplicationContext()

    @Before
    fun setUp() {
        // Enable ActivityNotFoundException for unresolved intents
        shadowOf(app).checkActivities(true)
    }

    private class Answer : MethodChannel.Result {
        val values = mutableListOf<Any?>()
        var errors = 0
        var missing = 0
        override fun success(result: Any?) {
            values.add(result)
        }

        override fun error(code: String, message: String?, details: Any?) {
            errors++
        }

        override fun notImplemented() {
            missing++
        }
    }

    private fun open(context: Context = app) = Answer().also {
        StorePage.handle(context, MethodCall("openPlayListing", null), it)
    }

    private fun install(pkg: String) {
        val name = ComponentName(pkg, "$pkg.Main")
        val pm = shadowOf(app.packageManager)
        pm.addActivityIfNotPresent(name)
        pm.addIntentFilterForActivity(
            name,
            IntentFilter(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addDataScheme("market")
            }
        )
    }

    @Test
    fun `Play is there - opens its listing by package name`() {
        install("com.android.vending")
        val a = open()
        assertEquals(listOf<Any?>(true), a.values)
        val i = shadowOf(app).nextStartedActivity
        assertNotNull(i)
        assertEquals(Intent.ACTION_VIEW, i?.action)
        assertEquals("market://details?id=com.esd.sis", i?.dataString)
        assertEquals("com.android.vending", i?.getPackage())
    }

    @Test
    fun `no Play - false, nothing opened`() {
        val a = open()
        assertEquals(listOf<Any?>(false), a.values)
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `another market app is never offered`() {
        install("com.other.market")
        val a = open()
        assertEquals(listOf<Any?>(false), a.values)
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `starting fails with an error - false`() {
        val broken = object : ContextWrapper(app) {
            override fun startActivity(intent: Intent?) {
                throw SecurityException("no")
            }
        }
        val a = open(broken)
        assertEquals(listOf<Any?>(false), a.values)
        assertEquals(0, a.errors)
    }

    @Test
    fun `arrives after before - false, nothing opened`() {
        install("com.android.vending")
        val before = System.currentTimeMillis() - 1
        val a = Answer()
        StorePage.handle(app, MethodCall("openPlayListing", mapOf("before" to before)), a)
        assertEquals(listOf<Any?>(false), a.values)
        assertNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `arrives before before - opens`() {
        install("com.android.vending")
        val before = System.currentTimeMillis() + 60_000
        val a = Answer()
        StorePage.handle(app, MethodCall("openPlayListing", mapOf("before" to before)), a)
        assertEquals(listOf<Any?>(true), a.values)
        assertNotNull(shadowOf(app).nextStartedActivity)
    }

    @Test
    fun `arrives just after before - nothing opens`() {
        install("com.android.vending")
        val before = System.currentTimeMillis() - 100
        val a = Answer()
        StorePage.handle(app, MethodCall("openPlayListing", mapOf("before" to before)), a)
        assertEquals(listOf<Any?>(false), a.values)
        assertNull(shadowOf(app).nextStartedActivity)
    }
}
