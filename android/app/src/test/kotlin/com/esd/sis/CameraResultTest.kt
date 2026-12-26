package com.esd.sis

import android.app.Activity
import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/** A wipe empties the camera folder, the photo being delivered stays, and a photo nobody takes is deleted. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], shadows = [NoEngineCameraActivity::class], instrumentedPackages = ["io.flutter.embedding.android"])
class CameraResultTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val captures = File(app.cacheDir, "captures")

    @Before
    fun clean() {
        captures.deleteRecursively()
        shadowOf(app).grantPermissions(android.Manifest.permission.CAMERA)
    }

    private fun file(name: String): File {
        captures.mkdirs()
        return File(captures, name).apply { writeBytes(byteArrayOf(1, 2, 3)) }
    }

    private class Shot(val rig: CameraRig, val photo: File, val requestCode: Int)

    /** The camera is open and has written its photo. */
    private fun cameraOpen(): Shot {
        val rig = CameraRig()
        rig.call("takePhoto")
        val started = shadowOf(rig.activity).nextStartedActivityForResult
        assertNotNull("setup: the camera was opened", started)
        val photo = rig.inUse
        assertNotNull("setup: the photo is in flight", photo)
        photo!!.parentFile!!.mkdirs()
        photo.writeBytes(byteArrayOf(1, 2, 3))
        return Shot(rig, photo, started.requestCode)
    }

    @Test
    fun `clean deletes every file but the one to keep`() {
        val a = file("a.jpg")
        val b = file("b.jpg")
        val keep = file("keep.jpg")
        CaptureFolder.clean(captures, keep)
        assertEquals(listOf(false, false, true), listOf(a.exists(), b.exists(), keep.exists()))
        CaptureFolder.clean(captures, null)
        assertTrue("nothing to keep: all gone", !keep.exists())
    }

    @Test
    fun `a wipe empties the camera folder and leaves the rest of the cache`() {
        val other = File(app.cacheDir, "other/keep.jpg").apply { parentFile!!.mkdirs(); writeBytes(byteArrayOf(4)) }
        val rig = CameraRig()
        val left = file("left.jpg")
        rig.call("clearCaptures")
        assertTrue("the left photo is gone", CameraRig.goneSoon(left))
        assertTrue("the rest of the cache stays", other.exists())
    }

    @Test
    fun `a wipe keeps the photo that is being delivered`() {
        val shot = cameraOpen()
        val left = file("left.jpg")
        shot.rig.call("clearCaptures")
        assertTrue("setup: the wipe ran", CameraRig.goneSoon(left))
        assertTrue("the photo in flight stays", shot.photo.exists())
    }

    @Test
    fun `a photo that is taken is deleted by its delivery`() {
        val shot = cameraOpen()
        shot.rig.result(shot.requestCode, Activity.RESULT_OK)
        assertTrue("the delivered photo is deleted", CameraRig.goneSoon(shot.photo))
    }

    @Test
    fun `restarted with a waiting result - the photo stays until the result comes`() {
        val shot = cameraOpen()
        val again = CameraRig(shot.rig.saved())
        val left = file("left.jpg")
        again.call("clearCaptures")
        assertTrue("setup: the wipe ran", CameraRig.goneSoon(left))
        assertTrue("the photo in flight stays", shot.photo.exists())
    }

    @Test
    fun `restarted with a waiting result - a result nobody takes deletes the photo and protects nothing`() {
        val shot = cameraOpen()
        val again = CameraRig(shot.rig.saved())
        assertEquals("setup: still protected", shot.photo, again.inUse)
        again.result(shot.requestCode, Activity.RESULT_OK)
        assertTrue("the photo nobody took is deleted", CameraRig.goneSoon(shot.photo))
        assertNull("nothing is protected any more", again.inUse)
    }
}
