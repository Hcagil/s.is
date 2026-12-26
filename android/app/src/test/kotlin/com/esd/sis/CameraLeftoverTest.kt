package com.esd.sis

import android.app.Application
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLooper
import java.io.File

/**
 * Tests that leftover camera photos are removed on next app start.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], shadows = [NoEngineFlutterActivity::class], instrumentedPackages = ["io.flutter.embedding.android"])
class CameraLeftoverTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val captures = File(app.cacheDir, "captures")

    @Before
    fun setUp() {
        if (captures.exists()) captures.deleteRecursively()
    }

    private fun leftover(name: String): File {
        captures.mkdirs()
        val f = File(captures, name)
        f.writeBytes(byteArrayOf(1, 2, 3))
        f.setLastModified(System.currentTimeMillis() - 60_000)
        return f
    }

    private fun start(): MainActivity =
        Robolectric.buildActivity(MainActivity::class.java, Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER))
            .create()
            .get()

    private fun goneSoon(f: File): Boolean {
        repeat(40) {
            if (!f.exists()) return true
            ShadowLooper.idleMainLooper()
            Thread.sleep(50)
        }
        return !f.exists()
    }

    @Test
    fun `a camera photo left by a killed app is removed at the next start`() {
        val f = leftover("left.jpg")
        assertTrue("setup", f.exists())
        start()
        assertTrue("the photo is still in the cache", goneSoon(f))
    }

    @Test
    fun `several left photos are all removed`() {
        val f1 = leftover("left1.jpg")
        val f2 = leftover("left2.jpg")
        val f3 = leftover("left3.jpg")
        start()
        assertTrue(goneSoon(f1))
        assertTrue(goneSoon(f2))
        assertTrue(goneSoon(f3))
    }

    @Test
    fun `the start leaves the rest of the cache alone`() {
        val other = File(app.cacheDir, "other/keep.jpg")
        other.parentFile?.mkdirs()
        other.writeBytes(byteArrayOf(4, 5, 6))
        val f = leftover("left.jpg")
        start()
        goneSoon(f)
        assertTrue(other.exists())
    }

    @Test
    fun `a start without the folder works`() {
        assertTrue(!captures.exists())
        start()
    }
}
