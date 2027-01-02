package com.esd.sis

import android.content.SharedPreferences
import org.json.JSONArray

/**
 * The private chats of this phone, ids only, a JSON array string the app writes too.
 */
object PrivateChats {
    private const val KEY = "flutter.sis.private_chats"

    private fun ids(prefs: SharedPreferences): List<String>? {
        return try {
            val jsonStr = prefs.getString(KEY, "[]") ?: "[]"
            val array = JSONArray(jsonStr)
            val list = mutableListOf<String>()
            for (i in 0 until array.length()) {
                list.add(array.getString(i))
            }
            list
        } catch (e: Exception) {
            null
        }
    }

    /** A tap on a notification already drawn: a missing list changes nothing. */
    fun refuses(prefs: SharedPreferences, chat: String, group: Boolean): Boolean =
        prefs.contains(KEY) && isPrivate(prefs, chat, group)

    /** At draw time: a missing list counts every one-to-one chat as private. */
    fun isPrivate(prefs: SharedPreferences, chat: String, group: Boolean): Boolean {
        if (!prefs.contains(KEY)) return !group
        val list = ids(prefs)
        return if (list != null) {
            chat in list
        } else {
            !group
        }
    }

    @Synchronized
    fun add(prefs: SharedPreferences, chat: String) {
        val list = ids(prefs)
        if (list == null) {
            return
        }
        if (chat in list) {
            return
        }
        val newList = list + chat
        prefs.edit().putString(KEY, JSONArray(newList).toString()).commit()
    }
}
