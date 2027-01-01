package com.esd.sis

import android.content.SharedPreferences
import org.json.JSONArray

/** The private chats of this phone, ids only (JSON array string; the app writes it too, lib/data/private_chat_list.dart). */
object PrivateChats {
    private const val KEY = "flutter.sis.private_chats"

    /** Empty when missing; null when unreadable. */
    private fun ids(prefs: SharedPreferences): List<String>? = try {
        val a = JSONArray(prefs.getString(KEY, "[]"))
        (0 until a.length()).map { a.getString(it) }
    } catch (e: Exception) {
        null
    }

    /** Unreadable list: private for a one-to-one chat. */
    fun isPrivate(prefs: SharedPreferences, chat: String, group: Boolean): Boolean = ids(prefs)?.contains(chat) ?: !group

    /** An unreadable list is left alone: overwriting it would open every other one-to-one chat. */
    @Synchronized fun add(prefs: SharedPreferences, chat: String) {
        val old = ids(prefs) ?: return
        if (chat !in old) prefs.edit().putString(KEY, JSONArray(old + chat).toString()).commit()
    }
}
