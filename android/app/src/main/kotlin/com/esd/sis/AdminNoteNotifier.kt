package com.esd.sis

import android.app.ActivityManager
import android.app.KeyguardManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

object AdminNoteNotifier {
    const val CHANNEL = "admin"

    // Lock-screen hidden version (owner decision still open): ONE constant each, so a change is one line.
    private val PUBLIC_TITLE = R.string.notification_public_title
    private val PUBLIC_BODY = R.string.admin_note_public_body // English only (owner Q-M-00473)

    private val KIND_RE = Regex("^[a-z_]{1,24}$")

    /** Draws the notification for [extras] (keys kind, user_id, e, n, ct). True when something was drawn. Never throws; never logs line, ct, e, n or ids. */
    fun handle(context: Context, extras: Bundle): Boolean {
        return try {
            if (extras.getString("kind") != "admin") return false
            val userId = extras.getString("user_id")
            if (userId.isNullOrEmpty()) return false
            val e = extras.getString("e")?.toIntOrNull()
            val n = extras.getString("n")?.toLongOrNull()
            val ct = extras.getString("ct")

            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            if (prefs.getString("flutter.sis.push_inbox_owner", null) != userId) return false

            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false

            val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            val activities = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            val appInForeground = !keyguard.isKeyguardLocked &&
                activities.runningAppProcesses?.any {
                    it.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND &&
                        it.processName == context.packageName
                } == true
            if (appInForeground) return false

            if (e != null && n != null && AdminNotePeek.alreadySeen(context, e, n)) return false

            val result = if (!ct.isNullOrEmpty() && e != null && n != null) {
                AdminNotePeek.peek(context, e, n, ct)
            } else {
                null
            }
            val line = result?.line?.takeIf { it.isNotEmpty() }
            val conv = result?.conv
            val kind = result?.kind

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    CHANNEL,
                    context.getString(R.string.channel_admin),
                    NotificationManager.IMPORTANCE_HIGH,
                )
                channel.description = context.getString(R.string.channel_admin_description)
                val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.createNotificationChannel(channel)
            }

            val tagKind = kind?.takeIf { KIND_RE.matches(it) } ?: "?"
            val tag = "admin:$tagKind"
            val id = 1
            val tap = InstantPush.tapIntent(context, id, "admin:" + (conv ?: "")) ?: return false

            val publicVersion = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setColor(ContextCompat.getColor(context, R.color.notification_accent))
                .setContentTitle(context.getString(PUBLIC_TITLE))
                .setContentText(context.getString(PUBLIC_BODY))
                .build()

            val notification = NotificationCompat.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_launcher_monochrome)
                .setColor(ContextCompat.getColor(context, R.color.notification_accent))
                .setContentTitle(context.getString(R.string.admin_note_title))
                .setContentText(line ?: context.getString(R.string.admin_note_generic_body))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setWhen(System.currentTimeMillis())
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setPublicVersion(publicVersion)
                .build()

            try {
                NotificationManagerCompat.from(context).notify(tag, id, notification)
            } catch (ex: SecurityException) {
                return false
            }
            // Only a note that opened raises the mark: a generic draw (a failed peek) must not block a retry or a later push for the same (e, n).
            if (e != null && n != null && result?.reason == "ok") {
                AdminNotePeek.markSeen(context, e, n)
            }
            true
        } catch (ex: Exception) {
            false
        }
    }
}
