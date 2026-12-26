package com.esd.sis

import android.app.Activity
import android.app.Application
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/** A window restored by Android with its old camera photo next to a window with a newer one. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], shadows = [NoEngineCameraActivity::class], instrumentedPackages = ["io.flutter.embedding.android"])
class CameraRestoredWindowTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val captures = File(app.cacheDir, "captures")

    @Before
    fun clean() {
        captures.deleteRecursively()
        shadowOf(app).grantPermissions(android.Manifest.permission.CAMERA)
    }

    private class Shot(val rig: CameraRig, val photo: File, val requestCode: Int)

    private class Two(val old: Shot, val newer: Shot, val restored: CameraRig)

    /** The camera is open; it has not written its photo yet. */
    private fun cameraOpen(rig: CameraRig = CameraRig()): Shot {
        rig.call("takePhoto")
        val started = shadowOf(rig.activity).nextStartedActivityForResult
        val photo = rig.inUse
        return Shot(rig, photo!!, started.requestCode)
    }

    private fun write(shot: Shot) {
        shot.photo.parentFile!!.mkdirs()
        shot.photo.writeBytes(byteArrayOf(1, 2, 3))
    }

    private fun restoredBesideNewer(): Two {
        val old = cameraOpen()
        val state = old.rig.saved()
        // Android kills the app; it starts again with another window, which opens the camera.
        val newer = cameraOpen(CameraRig(newProcess = true))
        assertNotEquals("setup: two photos", old.photo, newer.photo)
        val restored = CameraRig(state, newProcess = false)
        // Written only now, so that no clean-up of a start has removed them.
        write(old)
        write(newer)
        return Two(old, newer, restored)
    }

    @Test
    fun `a restored window does not take the place of a newer photo in use`() {
        val two = restoredBesideNewer()
        assertEquals(two.newer.photo, two.restored.inUse)
    }

    @Test
    fun `a wipe after the restore keeps the newer photo`() {
        val two = restoredBesideNewer()
        val left = File(captures, "left.jpg").apply { writeBytes(byteArrayOf(4)) }
        two.restored.call("clearCaptures")
        assertTrue("setup: the wipe ran", CameraRig.goneSoon(left))
        assertTrue("the newer photo stays", two.newer.photo.exists())
    }

    @Test
    fun `a result nobody takes in the restored window deletes only its own photo`() {
        val two = restoredBesideNewer()
        two.restored.result(two.old.requestCode, Activity.RESULT_OK)
        assertTrue("its own photo is deleted", CameraRig.goneSoon(two.old.photo))
        assertTrue("the newer photo stays", two.newer.photo.exists())
        assertEquals("and is still in use", two.newer.photo, two.restored.inUse)
    }

    @Test
    fun `after that result the newer photo is still delivered and then deleted`() {
        val two = restoredBesideNewer()
        two.restored.result(two.old.requestCode, Activity.RESULT_OK)
        assertTrue(CameraRig.goneSoon(two.old.photo))
        two.newer.rig.result(two.newer.requestCode, Activity.RESULT_OK)
        assertTrue("the delivered photo is deleted", CameraRig.goneSoon(two.newer.photo))
    }
}
