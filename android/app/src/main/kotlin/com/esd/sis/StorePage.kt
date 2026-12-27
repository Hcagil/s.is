package com.esd.sis

import android.content.Context
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** The sis/store channel; the package is named so no other app can be offered. */
internal object StorePage {
    fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "openPlayListing") return result.notImplemented()
        // Dart has stopped waiting and opens the web page: a late start would be a second page.
        val before = call.argument<Number>("before")?.toLong()
        if (before != null && System.currentTimeMillis() > before) return result.success(false)
        try {
            val uri = Uri.parse("market://details?id=com.esd.sis")
            context.startActivity(Intent(Intent.ACTION_VIEW, uri).setPackage("com.android.vending").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            result.success(true)
        } catch (e: Exception) {
            // No Play, or starting it was refused: false, so the web page comes next.
            result.success(false)
        }
    }
}
