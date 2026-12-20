package com.esd.sis

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

object AdminNotePeek {
    /** line/kind/conv are null unless reason == "ok". reason is a fixed code, never text. */
    data class Result(val line: String?, val kind: String?, val conv: String?, val reason: String)

    /** Test seam: replaces the engine. */
    @Volatile var override: ((Int, Long, String) -> Result)? = null

    private const val CHANNEL = "com.esd.sis/peek"
    private const val ENTRY_LIBRARY = "package:sis/features/admin_panels/data/admin_note_peek_entry.dart"
    private const val ENTRY_FUNCTION = "adminNotePeekMain"
    private const val TIMEOUT_MS = 3000L
    private const val WRITE_GRACE_MS = 300L
    private const val PREFS = "FlutterSharedPreferences"
    private const val SEEN_KEY = "flutter.sis.admin_note_seen"
    private val REASON_RE = Regex("^[a-z_]{1,24}(:[A-Za-z0-9_]{1,40})?$")

    /** Blocks up to TIMEOUT_MS (3000); call from the draw thread only. Main thread -> Result(null,null,null,"main_thread"). Engine errors -> reason "other:" + simple class name (same sanitising as PeekRunner). No answer in time -> "timeout". */
    fun peek(context: Context, epoch: Int, n: Long, ct: String): Result {
        val o = override
        if (o != null) return o(epoch, n, ct)
        if (Looper.myLooper() == Looper.getMainLooper()) {
            return Result(null, null, null, "main_thread")
        }

        val latch = CountDownLatch(1)
        val result = AtomicReference<Map<*, *>?>(null)
        val dartReason = AtomicReference<String?>(null)
        val engineRef = AtomicReference<FlutterEngine?>(null)
        val main = Handler(Looper.getMainLooper())

        main.post {
            try {
                val app = context.applicationContext
                val loader = FlutterInjector.instance().flutterLoader()
                loader.startInitialization(app)
                loader.ensureInitializationComplete(app, null)
                // false: do not register every plugin of the app; only the three below.
                val flutter = FlutterEngine(app, null, false)
                engineRef.set(flutter)
                flutter.plugins.add(com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin())
                flutter.plugins.add(com.github.dart_lang.jni.JniPlugin())
                flutter.plugins.add(com.github.dart_lang.jni_flutter.JniFlutterPlugin())
                MethodChannel(flutter.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, res ->
                    when (call.method) {
                        "take" -> res.success(
                            mapOf(
                                "e" to epoch.toString(),
                                "n" to n.toString(),
                                "ct" to ct,
                            ),
                        )
                        "done" -> {
                            val m = call.arguments as? Map<*, *>
                            result.set(m)
                            dartReason.set(m?.get("reason") as? String)
                            res.success(null)
                            latch.countDown()
                        }
                        else -> res.notImplemented()
                    }
                }
                flutter.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), ENTRY_LIBRARY, ENTRY_FUNCTION),
                )
            } catch (t: Throwable) {
                dartReason.set("other:" + t.javaClass.simpleName.take(40).replace(Regex("[^A-Za-z0-9_]"), "_"))
                latch.countDown()
            }
        }
        val finished = latch.await(TIMEOUT_MS, TimeUnit.MILLISECONDS) || latch.await(WRITE_GRACE_MS, TimeUnit.MILLISECONDS)
        main.post { engineRef.get()?.destroy() }
        if (!finished) return Result(null, null, null, "timeout")
        return finish(result.get(), dartReason.get())
    }

    private fun finish(m: Map<*, *>?, reasonRaw: String?): Result {
        val line = m?.get("line") as? String
        val kind = m?.get("kind") as? String
        val conv = m?.get("conv") as? String
        val ok = !line.isNullOrEmpty() && (reasonRaw == null || reasonRaw == "ok")
        val reason = when {
            ok -> "ok"
            reasonRaw != null && reasonRaw != "ok" && REASON_RE.matches(reasonRaw) -> reasonRaw
            else -> "other:unknown"
        }
        if (reason != "ok") return Result(null, null, null, reason)
        return Result(line, kind, conv, reason)
    }

    /** True when (epoch, n) is NOT above the stored high-water mark, so the note must be dropped. A missing or unparsable value means nothing seen. */
    fun alreadySeen(context: Context, epoch: Int, n: Long): Boolean {
        val stored = parseMark(context) ?: return false
        return le(epoch, n, stored.first, stored.second)
    }

    /** Raises the mark to (epoch, n); never lowers it. */
    fun markSeen(context: Context, epoch: Int, n: Long) {
        val stored = parseMark(context)
        if (stored != null && le(epoch, n, stored.first, stored.second)) return
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .putString(SEEN_KEY, "$epoch:$n")
            .apply()
    }

    private fun parseMark(context: Context): Pair<Int, Long>? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .getString(SEEN_KEY, null) ?: return null
        val parts = raw.split(":")
        if (parts.size != 2) return null
        val e = parts[0].toIntOrNull() ?: return null
        val n = parts[1].toLongOrNull() ?: return null
        return Pair(e, n)
    }

    /** Pair compare: (e1,n1) <= (e2,n2). */
    private fun le(e1: Int, n1: Long, e2: Int, n2: Long): Boolean =
        e1 < e2 || (e1 == e2 && n1 <= n2)
}
