package com.esd.sis

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.VisibleForTesting
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Opens the locked small picture of a photo or video for its notification, in Dart (peekPictureMain in a short-lived headless engine), in memory only. Pictures that wait together, such as an album's, share one engine. Nothing here is logged. */
object PictureOpener {
    private const val CHANNEL = "com.esd.sis/peek_picture"
    private const val ENTRY_LIBRARY = "package:sis/features/notifications/data/push_peek_entry.dart"
    private const val WAIT_MS = 2500L

    /** Test seam: when set, replaces the engine (unit tests cannot start Flutter). */
    @VisibleForTesting @Volatile var override: ((String, ByteArray) -> ByteArray?)? = null

    private class Job(val key: String, val sealed: ByteArray) {
        val latch = CountDownLatch(1)
        @Volatile var plain: ByteArray? = null
    }

    // The three below are used on the main thread only.
    private val waiting = ArrayDeque<Job>()
    private var current: Job? = null
    private var engine: FlutterEngine? = null

    /** The picture inside [sealed], opened with the file's [key] (base64), or null when it does not open or takes longer than [WAIT_MS]. Blocks: call it off the main thread. */
    fun open(context: Context, key: String, sealed: ByteArray): ByteArray? {
        override?.let { return it(key, sealed) }
        if (Looper.myLooper() == Looper.getMainLooper()) return null
        val app = context.applicationContext
        val job = Job(key, sealed)
        val main = Handler(Looper.getMainLooper())
        main.post {
            waiting.addLast(job)
            if (engine == null) start(app, main)
        }
        if (!job.latch.await(WAIT_MS, TimeUnit.MILLISECONDS)) {
            main.post {
                waiting.remove(job)
                // The engine hangs on this picture, or never asked for one: the next picture gets a new engine.
                if (current === job || waiting.isEmpty()) {
                    current = null
                    engine?.destroy()
                    engine = null
                    if (waiting.isNotEmpty()) start(app, main)
                }
            }
        }
        return job.plain
    }

    private fun start(app: Context, main: Handler) {
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)
            // false: no plugin at all, only the Rust library is used.
            val flutter = FlutterEngine(app, null, false)
            engine = flutter
            MethodChannel(flutter.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, res ->
                when (call.method) {
                    "take" -> {
                        val next = if (engine === flutter) waiting.removeFirstOrNull() else null
                        if (next != null) {
                            current = next
                            res.success(mapOf("key" to next.key, "sealed" to next.sealed))
                        } else {
                            // Dart ends now, so a picture that comes later starts a new engine.
                            res.success(null)
                            if (engine === flutter) {
                                engine = null
                                main.post { flutter.destroy() }
                            }
                        }
                    }
                    "done" -> {
                        if (engine === flutter) {
                            current?.plain = (call.arguments as? Map<*, *>)?.get("plain") as? ByteArray
                            current?.latch?.countDown()
                            current = null
                        }
                        res.success(null)
                    }
                    else -> res.notImplemented()
                }
            }
            flutter.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), ENTRY_LIBRARY, "peekPictureMain"),
            )
        } catch (t: Throwable) {
            android.util.Log.w("PictureOpener", "engine failed: ${t.javaClass.simpleName}")
            engine?.destroy()
            engine = null
            waiting.forEach { it.latch.countDown() }
            waiting.clear()
        }
    }
}
