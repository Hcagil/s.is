package com.esd.sis

import android.app.Activity
import android.app.Application
import android.content.Intent
import android.os.Bundle
import androidx.core.content.FileProvider
import androidx.savedstate.SavedStateRegistryController
import androidx.test.core.app.ApplicationProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import org.robolectric.Robolectric
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.annotation.RealObject
import org.robolectric.shadows.ShadowActivity
import org.robolectric.shadows.ShadowLooper
import org.robolectric.util.ReflectionHelpers
import java.io.File
import java.nio.ByteBuffer

/** Stands in for the parts of the Flutter activity that need the engine; MainActivity's own code runs. */
@Implements(FlutterFragmentActivity::class)
class NoEngineCameraActivity : ShadowActivity() {
    @RealObject
    private lateinit var real: FlutterFragmentActivity

    @Implementation
    protected fun onCreate(savedInstanceState: Bundle?) {
        ReflectionHelpers.setField(Activity::class.java, real, "mCalled", true)
    }

    @Implementation
    protected fun configureFlutterEngine(engine: FlutterEngine) = Unit

    @Implementation
    protected fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) = Unit
}

/** One running MainActivity whose platform channels can be called as Dart calls them. */
class CameraRig(
    state: Bundle? = null,
    intent: Intent = Intent(Intent.ACTION_MAIN),
    newProcess: Boolean = state != null,
) {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val captures = File(app.cacheDir, "captures")

    /** Left before the start; when it is gone, the clean-up of the start is over. */
    private val marker = File(captures, "marker.jpg").apply {
        captures.mkdirs()
        writeBytes(byteArrayOf(0))
    }

    init {
        // Android killed the old process: what it knew is gone, only the saved state is left.
        if (newProcess) {
            MainActivity::class.java.getDeclaredField("captureInUse").apply { isAccessible = true }.set(null, null)
        }
    }

    private val controller: ActivityController<MainActivity> =
        Robolectric.buildActivity(MainActivity::class.java, intent).create(state)
    val activity: MainActivity = controller.get()
    private val dart = DartExecutor(
        object : FlutterJNI() {
            override fun cleanupMessageData(messageData: Long) = Unit
        },
        app.assets,
    )

    init {
        val unsafe = Class.forName("sun.misc.Unsafe")
        val u = unsafe.getDeclaredField("theUnsafe").apply { isAccessible = true }.get(null)
        val engine = unsafe.getMethod("allocateInstance", Class::class.java)
            .invoke(u, FlutterEngine::class.java) as FlutterEngine
        ReflectionHelpers.setField(engine, "dartExecutor", dart)
        // The skipped onCreate does this; without it the activity cannot save its state.
        ReflectionHelpers.getField<SavedStateRegistryController>(activity, "savedStateRegistryController")
            .performRestore(null)
        activity.configureFlutterEngine(engine)
        // The provider keeps the folders of the test before; each test has its own.
        ReflectionHelpers.getStaticField<MutableMap<*, *>>(FileProvider::class.java, "sCache").clear()
        check(goneSoon(marker)) { "setup: the clean-up of the start did not run" }
    }

    /** Dart calls [method] on the picker channel. */
    fun call(method: String) {
        val messenger = ReflectionHelpers.getField<Any>(dart, "dartMessenger")
        val body = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall(method, null))
        body.flip()
        messenger.javaClass.getMethod(
            "handleMessageFromDart",
            String::class.java,
            ByteBuffer::class.java,
            Int::class.javaPrimitiveType,
            Long::class.javaPrimitiveType,
        ).apply { isAccessible = true }.invoke(messenger, "sis/external_picker", body, 1, 0L)
        ShadowLooper.idleMainLooper()
    }

    /** The camera file that is in flight now. */
    val inUse: File?
        get() = MainActivity::class.java.getDeclaredField("captureInUse")
            .apply { isAccessible = true }.get(activity) as File?

    /** Android delivers the result of the camera. */
    fun result(requestCode: Int, resultCode: Int) {
        Activity::class.java.getDeclaredMethod(
            "onActivityResult",
            Int::class.javaPrimitiveType,
            Int::class.javaPrimitiveType,
            Intent::class.java,
        ).apply { isAccessible = true }.invoke(activity, requestCode, resultCode, null)
        ShadowLooper.idleMainLooper()
    }

    /** What Android keeps when it kills the app while the camera is open. */
    fun saved(): Bundle = Bundle().also { b ->
        MainActivity::class.java.getDeclaredMethod("onSaveInstanceState", Bundle::class.java)
            .apply { isAccessible = true }.invoke(activity, b)
    }

    companion object {
        /** Waits up to 3 s, because the clean-up runs on another thread. */
        fun goneSoon(f: File): Boolean {
            repeat(60) {
                if (!f.exists()) return true
                ShadowLooper.idleMainLooper()
                Thread.sleep(50)
            }
            return !f.exists()
        }
    }
}
