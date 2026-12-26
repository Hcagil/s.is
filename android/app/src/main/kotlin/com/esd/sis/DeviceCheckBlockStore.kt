package com.esd.sis

import android.content.Context
import com.google.android.gms.auth.blockstore.Blockstore
import com.google.android.gms.auth.blockstore.DeleteBytesRequest
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest
import com.google.android.gms.auth.blockstore.StoreBytesData
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class DeviceCheckBlockStore(private val context: Context) {
    companion object {
        private const val KEY = "sis.devicecheck.blockstore"
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        val client = Blockstore.getClient(context)
        try {
            when (call.method) {
                "write" -> {
                    val value = call.arguments as? String ?: run {
                        result.error("bad", "no value", null)
                        return
                    }
                    val data = StoreBytesData.Builder()
                        .setBytes(value.toByteArray())
                        .setKey(KEY)
                        .setShouldBackupToCloud(true)
                        .build()
                    client.storeBytes(data)
                        .addOnSuccessListener { result.success(null) }
                        .addOnFailureListener { e -> result.error("unavailable", e.message ?: e.javaClass.simpleName, null) }
                }
                "read" -> {
                    val request = RetrieveBytesRequest.Builder()
                        .setKeys(listOf(KEY))
                        .build()
                    client.retrieveBytes(request)
                        .addOnSuccessListener { response ->
                            val bytes = response.blockstoreDataMap[KEY]?.bytes
                            result.success(bytes?.let { String(it) })
                        }
                        .addOnFailureListener { e -> result.error("unavailable", e.message ?: e.javaClass.simpleName, null) }
                }
                "delete" -> {
                    val request = DeleteBytesRequest.Builder()
                        .setKeys(listOf(KEY))
                        .build()
                    client.deleteBytes(request)
                        .addOnSuccessListener { result.success(null) }
                        .addOnFailureListener { e -> result.error("unavailable", e.message ?: e.javaClass.simpleName, null) }
                }
                "e2e" -> {
                    client.isEndToEndEncryptionAvailable()
                        .addOnSuccessListener { value -> result.success(value) }
                        .addOnFailureListener { e -> result.error("unavailable", e.message ?: e.javaClass.simpleName, null) }
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("unavailable", e.message ?: e.javaClass.simpleName, null)
        }
    }
}
