package com.esd.sis

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Records when a push reached the process, and draws it at once with [InstantPush], the only
 * drawer of chat notifications on Android: the Flutter plugin hands a not-high push to a deferred
 * job that Doze or app standby can hold for 10-50 minutes, and its Dart handler no longer draws,
 * only writes the push receipt (so a Reply button is always the unlock-protected native action).
 * The Dart handler (onBackgroundPush) reads and removes the value to put native arrival time,
 * FCM delivered/original priority and whether this receiver drew the push into the push
 * receipt. The note is written at once as queued (",q") and settled after the draw (",n" drawn,
 * none otherwise); the draw itself runs on one background thread under goAsync, in arrival
 * order, because InstantPush paces its posts by sleeping.
 */
class PushArrivalReceiver : BroadcastReceiver() {
    companion object {
        // Doze has held the Dart job 10-50 min; a note removed before the job runs makes Dart alert a
        // second time, so an unread note is kept a day.
        private const val STALE_AFTER_MS = 24L * 60 * 60 * 1000

        // One thread keeps the draws in arrival order and the pacing gap between them (InstantPush.pace sleeps, which the main thread must never do); [queued] counts pushes accepted and not yet drawn.
        private val executor = Executors.newSingleThreadExecutor()
        private val queued = AtomicInteger(0)

        // Downloads of notification pictures (InstantPush.attachPicture), off the draw thread so a slow download never delays the next message's text.
        private val pictureExecutor = Executors.newCachedThreadPool()

        // ponytail: past 15 queued pushes the 300 ms pacing sleep is skipped, so a burst cannot hold goAsync past the ~10 s receiver limit; raise only if the limit is measured higher.
        const val PACE_CAP = 15
    }

    override fun onReceive(context: Context, intent: Intent) {
        try {
            val extras = intent.extras ?: return
            if (extras.getString("kind") == "admin") {
                onAdmin(context, extras)
                return
            }
            val id = extras.getString("message_id") ?: return
            if (!id.matches(Regex("^[0-9a-fA-F-]{36}$"))) return

            val delivered = extras.getString("google.delivered_priority") ?: "?"
            val original = extras.getString("google.original_priority") ?: "?"

            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val key = "flutter.sis.push_arrival.$id"
            val head = "${System.currentTimeMillis()},$delivered,$original"
            // Noted at once with ",q" (queued to be drawn) so the Dart handler, which may start before a paced draw ends, still counts the push as drawn here; the draw then settles it.
            prefs.edit().putString(key, "$head,q").apply()
            val depth = queued.incrementAndGet()
            val pending = goAsync() // null when called directly (unit tests): draw inline
            val work = Runnable {
                var handedOff = false
                try {
                    val drawn = InstantPush.show(context, extras, postSummaryNow = queued.get() <= 1, paced = depth <= PACE_CAP)
                    val peekReason = PeekRunner.takeReason(id)
                    if (prefs.contains(key)) prefs.edit().putString(key, if (drawn) "$head,n" + (peekReason?.let { ",peek=$it" } ?: "") else head).apply()
                    // The picture of a photo or video is fetched on its own thread, so the next push is not held up behind a download; the receiver stays open until that thread is done.
                    if (drawn && pending != null && InstantPush.wantsPicture(extras)) {
                        pictureExecutor.execute {
                            try {
                                InstantPush.attachPicture(context, extras)
                            } finally {
                                pending.finish()
                            }
                        }
                        handedOff = true
                    }
                } catch (e: Exception) {
                    // A measurement must never break push delivery.
                } finally {
                    queued.decrementAndGet()
                    if (!handedOff) pending?.finish()
                }
            }
            if (pending == null) {
                work.run()
            } else {
                try {
                    executor.execute(work)
                } catch (e: Exception) {
                    // A rejected task never runs its finally: settle the count and release the receiver here.
                    queued.decrementAndGet()
                    pending.finish()
                }
            }
            housekeeping(prefs)
        } catch (e: Exception) {
            // A measurement must never break push delivery.
        }
    }

    /** An admin-note push (kind admin): drawn by AdminNoteNotifier on the draw thread. The arrival note (key admin:<e>:<n>, e and n are numbers) lets the push receipt diagnostics read priorities; it never holds the line. */
    private fun onAdmin(context: Context, extras: android.os.Bundle) {
        val e = extras.getString("e")?.toIntOrNull()
        val n = extras.getString("n")?.toLongOrNull()
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val key = if (e != null && n != null) "flutter.sis.push_arrival.admin:$e:$n" else null
        val head = "${System.currentTimeMillis()},${extras.getString("google.delivered_priority") ?: "?"},${extras.getString("google.original_priority") ?: "?"}"
        if (key != null) prefs.edit().putString(key, "$head,q").apply()
        val pending = goAsync() // null when called directly (unit tests): draw inline
        val work = Runnable {
            try {
                val drawn = AdminNoteNotifier.handle(context, extras)
                val reason = AdminNoteNotifier.takeFailReason()
                // ",peek=<code>" only when the line did not open; the app sends it with the push receipts (PushReceiptLog.addAdminReasons).
                // Only while the ",q" note from above is still there and the push is still this member's: a sign-out or another member during the draw leaves no note.
                val mine = prefs.getString("flutter.sis.push_inbox_owner", null) == extras.getString("user_id")
                if (key != null && !mine) {
                    prefs.edit().remove(key).apply()
                } else if (key != null && prefs.contains(key)) {
                    prefs.edit().putString(key, if (drawn) "$head,n" + (reason?.let { ",peek=$it" } ?: "") else head).apply()
                }
            } catch (ex: Exception) {
                // A measurement must never break push delivery.
            } finally {
                pending?.finish()
            }
        }
        if (pending == null) {
            work.run()
        } else {
            try {
                executor.execute(work)
            } catch (ex: Exception) {
                pending.finish()
            }
        }
    }

    private fun housekeeping(prefs: SharedPreferences) {
        try {
            val now = System.currentTimeMillis()
            val editor = prefs.edit()

            // Housekeeping: a value the Dart handler never read goes after a day.
            for (key in prefs.all.keys) {
                if (key.startsWith("flutter.sis.push_arrival.")) {
                    val value = prefs.getString(key, null)
                    if (value != null && value.contains(",")) {
                        try {
                            val at = value.substringBefore(",").toLong()
                            if (now - at > STALE_AFTER_MS) editor.remove(key)
                        } catch (_: NumberFormatException) {
                            // Ignore invalid entries
                        }
                    }
                }
            }

            editor.apply()
        } catch (e: Exception) {
            // A measurement must never break push delivery.
        }
    }
}
