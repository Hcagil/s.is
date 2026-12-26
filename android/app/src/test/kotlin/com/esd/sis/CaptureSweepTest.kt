package com.esd.sis

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import java.io.File
import org.junit.Test
import org.junit.Assert.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CaptureSweepTest {

    private val context: Context = ApplicationProvider.getApplicationContext()

    private fun capture(name: String, ageHours: Long): File {
        val dir = File(context.cacheDir, "captures").apply { mkdirs() }
        return File(dir, name).apply {
            writeText("x")
            setLastModified(System.currentTimeMillis() - ageHours * 60 * 60 * 1000)
        }
    }

    @Test
    fun `a capture older than 24 hours is removed`() {
        val file = capture("old.jpg", 25)
        ShareIntakeReader(context).cleanStale()
        assertFalse(file.exists())
    }

    @Test
    fun `control - a capture younger than 24 hours stays`() {
        val file = capture("new.jpg", 23)
        ShareIntakeReader(context).cleanStale()
        assertTrue(file.exists())
    }
}
