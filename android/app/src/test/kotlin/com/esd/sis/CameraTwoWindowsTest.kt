package com.esd.sis

import android.app.Activity
import android.app.Application
import android.content.Intent
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/** Two windows of the app in one process: the second never deletes the camera photo of the first. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], shadows = [NoEngineCameraActivity::class], instrumentedPackages = ["io.flutter.embedding.android"])
class CameraTwoWindowsTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val captures = File(app.cacheDir, "captures")

    @Before
    fun clean() {
        captures.deleteRecursively()
        shadowOf(app).grantPermissions(android.Manifest.permission.CAMERA)
    }

    private class Shot(val rig: CameraRig, val photo: File, val requestCode: Int)

    /** The camera is open; it has not written its photo yet. */
    private fun cameraOpen(): Shot {
        val rig = CameraRig()
        rig.call("takePhoto")
        val started = shadowOf(rig.activity).nextStartedActivityForResult
        val photo = rig.inUse
        return Shot(rig, photo!!, started.requestCode)
    }

    private fun write(shot: Shot) {
        shot.photo.parentFile!!.mkdirs()
        shot.photo.writeBytes(byteArrayOf(1, 2, 3))
    }

    private fun share() = CameraRig(
        intent = Intent(Intent.ACTION_SEND)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, "hi")
    )

    @Test
    fun `the start of a second window keeps the photo of the first`() {
        val shot = cameraOpen()
        write(shot)
        share()
        assertTrue("the photo in flight stays", shot.photo.exists())
    }

    @Test
    fun `a wipe asked through the second window keeps the photo of the first`() {
        val shot = cameraOpen()
        val second = share()
        write(shot)
        val left = File(captures, "left.jpg").apply { writeBytes(byteArrayOf(4)) }
        second.call("clearCaptures")
        assertTrue("setup: the wipe ran", CameraRig.goneSoon(left))
        assertTrue("the photo in flight stays", shot.photo.exists())
    }

    @Test
    fun `after the delivery in the first window the photo is gone`() {
        val shot = cameraOpen()
        share()
        write(shot)
        assertTrue("setup", shot.photo.exists())
        shot.rig.result(shot.requestCode, Activity.RESULT_OK)
        assertTrue("the delivered photo is deleted", CameraRig.goneSoon(shot.photo))
    }

    @Test
    fun `the start of a second window still removes a left photo`() {
        val shot = cameraOpen()
        write(shot)
        val left = File(captures, "left.jpg").apply { writeBytes(byteArrayOf(4)) }
        share()
        assertTrue("the left photo is gone", CameraRig.goneSoon(left))
    }
}
