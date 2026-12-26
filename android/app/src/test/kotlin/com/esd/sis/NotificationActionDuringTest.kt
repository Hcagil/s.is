package com.esd.sis

import android.Manifest
import android.app.ActivityManager
import android.app.Application
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.RemoteInput
import androidx.test.core.app.ApplicationProvider
import java.io.File
import java.net.InetAddress
import java.net.ServerSocket
import java.security.KeyStore
import java.security.cert.X509Certificate
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.AfterClass
import org.junit.Before
import org.junit.BeforeClass
import kotlin.concurrent.thread
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowLog
import org.robolectric.shadows.ShadowLooper

/**
 * Tests for notification actions while a test is running.
 */
private const val M1 = "6f1b7c1e-2a55-4c1f-9e0a-0d7f7b1a2c3d"
private const val M2 = "7e2c8d2f-3b66-5d2f-0a1b-1e8f9a2b3c4d"
private val DURING_TOK = fixtureActionToken("mark_read", "reply")
private const val D1 = "11111111-1111-1111-1111-111111111111"
private const val D2 = "22222222-2222-2222-2222-222222222222"

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationActionDuringTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
    private val manager = app.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private val chat = "c-private-chat"
    private val chatId = InstantPush.notificationId(chat)

    @Before
    fun setUp() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        shadowOf(manager).setNotificationsEnabled(true)
        val am = app.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        shadowOf(am).setProcesses(
            listOf(
                ActivityManager.RunningAppProcessInfo().apply {
                    processName = app.packageName
                    pid = android.os.Process.myPid()
                    importance = ActivityManager.RunningAppProcessInfo.IMPORTANCE_CACHED
                },
            ),
        )
        prefs.edit().clear().putString("flutter.sis.push_inbox_owner", "member-a").commit()
        ShadowLog.clear()
        gate = null
        requested = CountDownLatch(1)
        status = "200 OK"
    }

    private fun push(token: String? = DURING_TOK, url: String? = DURING_URL, msg: String = M1, body: String = "hello there") =
        Intent("com.google.android.c2dm.intent.RECEIVE").apply {
            putExtras(
                Bundle().apply {
                    putString("message_id", msg)
                    putString("conversation_id", chat)
                    putString("title", "Edge Team")
                    putString("body", body)
                    putString("sender", "Ann Sender")
                    putString("chat", "Edge Team")
                    putString("user_id", "member-a")
                    putString("google.original_priority", "normal")
                    putString("google.delivered_priority", "normal")
                    if (token != null) putString("action_token", token)
                    if (url != null) putString("action_url", url)
                },
            )
        }

    private fun arrives(token: String? = DURING_TOK, url: String? = DURING_URL, msg: String = M1, body: String = "hello there") =
        PushArrivalReceiver().onReceive(app, push(token, url, msg, body))

    private fun posted() = shadowOf(manager).getNotification(chatId)

    private fun lines(n: android.app.Notification) =
        NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)
            ?.messages?.map { it.text.toString() }
            ?: listOf(n.extras.getCharSequence(NotificationCompat.EXTRA_TEXT).toString())

    private fun waitFor(what: String, check: () -> Boolean) {
        val until = System.currentTimeMillis() + 10_000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            if (check()) return
            Thread.sleep(25)
        }
        throw AssertionError("timed out waiting for: $what")
    }

    private fun tapReply(url: String, text: String) {
        val intent = NotificationActionReceiver.intentFor(app, chat, DURING_TOK, url, true)
        RemoteInput.addResultsToIntent(
            arrayOf(RemoteInput.Builder(NotificationActionReceiver.KEY_REPLY).build()),
            intent,
            Bundle().apply { putCharSequence(NotificationActionReceiver.KEY_REPLY, text) },
        )
        app.sendBroadcast(intent)
        ShadowLooper.idleMainLooper()
    }

    private fun tapMarkRead(url: String) {
        app.sendBroadcast(NotificationActionReceiver.intentFor(app, chat, DURING_TOK, url, false))
        ShadowLooper.idleMainLooper()
    }

    @Test
    fun `control - mark read that works removes the notification`() {
        arrives()
        tapMarkRead(DURING_URL)
        waitFor("gone") { posted() == null }
    }

    @Test
    fun `a message arriving while mark read runs keeps its notification`() {
        gate = CountDownLatch(1)
        arrives(msg = D1, body = "first one")
        tapMarkRead(DURING_URL)
        assertTrue(requested.await(10, TimeUnit.SECONDS))
        arrives(msg = D2, body = "second one")
        ShadowLooper.idleMainLooper()
        assertTrue("both drawn before the answer: ${lines(posted()!!)}", lines(posted()!!).any { it.contains("first one") } && lines(posted()!!).any { it.contains("second one") })
        gate!!.countDown()
        val until = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            Thread.sleep(25)
        }
        assertNotNull("the newer message keeps its notification", posted())
        assertTrue("have ${lines(posted()!!)}", lines(posted()!!).any { it.contains("second one") })
        assertTrue("have ${lines(posted()!!)}", lines(posted()!!).none { it.contains("first one") })
    }

    @Test
    fun `a message arriving while a reply runs keeps its notification`() {
        gate = CountDownLatch(1)
        arrives(msg = D1, body = "first one")
        tapReply(DURING_URL, "my answer")
        assertTrue(requested.await(10, TimeUnit.SECONDS))
        arrives(msg = D2, body = "second one")
        ShadowLooper.idleMainLooper()
        assertTrue("both drawn before the answer: ${lines(posted()!!)}", lines(posted()!!).any { it.contains("first one") } && lines(posted()!!).any { it.contains("second one") })
        gate!!.countDown()
        val until = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            Thread.sleep(25)
        }
        assertNotNull("the newer message keeps its notification", posted())
        assertTrue("have ${lines(posted()!!)}", lines(posted()!!).any { it.contains("second one") })
        assertTrue("have ${lines(posted()!!)}", lines(posted()!!).none { it.contains("first one") })
    }

    @Test
    fun `a server that refuses leaves the messages and says not marked`() {
        status = "403 Forbidden"
        arrives()
        tapMarkRead(DURING_URL)
        assertTrue(requested.await(10, TimeUnit.SECONDS))
        waitFor("the failure line, have ${posted()?.let { lines(it) }}") {
            posted()?.let { n -> lines(n).any { it.contains("Not marked as read") } } == true
        }
        assertTrue(lines(posted()!!).any { it.contains("hello there") })
    }

    @Test
    fun `a newer message with the same text as the reply stays visible`() {
        gate = CountDownLatch(1)
        arrives(msg = D1, body = "first one")
        tapReply(DURING_URL, "ok")
        assertTrue(requested.await(10, TimeUnit.SECONDS))
        arrives(msg = D2, body = "ok")
        ShadowLooper.idleMainLooper()
        gate!!.countDown()
        val until = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            Thread.sleep(25)
        }
        val msgs = NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(posted()!!)!!.messages
        assertEquals("have ${lines(posted()!!)}", 1, msgs.count { it.text.toString() == "ok" && it.person?.name?.toString() == "Ann Sender" })
        assertTrue(msgs.none { it.text.toString() == "first one" })
    }

    @Test
    fun `after a reply with a newer message, Reply still needs an unlock`() {
        gate = CountDownLatch(1)
        arrives(msg = D1, body = "first one")
        tapReply(DURING_URL, "my answer")
        assertTrue(requested.await(10, TimeUnit.SECONDS))
        arrives(msg = D2, body = "second one")
        ShadowLooper.idleMainLooper()
        gate!!.countDown()
        val until = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < until) {
            ShadowLooper.idleMainLooper()
            Thread.sleep(25)
        }
        val (markRead, reply) = posted()!!.actions!!.toList()
        assertTrue("Reply must require unlock", reply.isAuthenticationRequired)
        assertFalse(markRead.isAuthenticationRequired)
        assertTrue(lines(posted()!!).any { it.contains("second one") })
    }

    companion object {
        @Volatile var gate: CountDownLatch? = null
        @Volatile var requested = CountDownLatch(1)
        @Volatile var status = "200 OK"
        private lateinit var socket: ServerSocket
        private lateinit var serverThread: Thread

        @JvmStatic
        @BeforeClass
        fun startServer() {
            // Create a temporary PKCS12 keystore
            val ksFile = File.createTempFile("act", ".p12").apply { delete() }
            val keytool = File(System.getProperty("java.home"), "bin/keytool").path
            val exit = ProcessBuilder(
                keytool,
                "-genkeypair",
                "-alias", "t",
                "-keyalg", "RSA",
                "-keysize", "2048",
                "-dname", "CN=127.0.0.1",
                "-ext", "SAN=ip:127.0.0.1,dns:localhost",
                "-validity", "2",
                "-storetype", "PKCS12",
                "-keystore", ksFile.path,
                "-storepass", "changeit",
                "-keypass", "changeit"
            ).redirectErrorStream(true).start().waitFor()
            if (exit != 0) throw RuntimeException("keytool failed")
            val ks = KeyStore.getInstance("PKCS12")
            ks.load(ksFile.inputStream(), "changeit".toCharArray())
            val kmf = KeyManagerFactory.getInstance("SunX509", "SunJSSE")
            kmf.init(ks, "changeit".toCharArray())
            val sslCtx = SSLContext.getInstance("TLS", "SunJSSE")
            sslCtx.init(kmf.keyManagers, null, null)
            val trustAll = object : X509TrustManager {
                override fun checkClientTrusted(c: Array<X509Certificate>, a: String) {}
                override fun checkServerTrusted(c: Array<X509Certificate>, a: String) {}
                override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
            }
            HttpsURLConnection.setDefaultSSLSocketFactory(
                SSLContext.getInstance("TLS", "SunJSSE").apply { init(null, arrayOf<TrustManager>(trustAll), null) }.socketFactory,
            )
            HttpsURLConnection.setDefaultHostnameVerifier { _, _ -> true }

            // Server socket
            socket = sslCtx.serverSocketFactory.createServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
            serverThread = thread(start = true, isDaemon = true) {
                while (!socket.isClosed) {
                    val conn = socket.accept()
                    thread(start = true) {
                        val input = conn.inputStream
                        val out = conn.outputStream
                        val sb = StringBuilder()
                        val buf = ByteArray(1024)
                        while (true) {
                            val r = input.read(buf)
                            if (r <= 0) break
                            sb.append(String(buf, 0, r))
                            if (sb.contains("\r\n\r\n")) break
                        }
                        requested.countDown()
                        gate?.await(10, TimeUnit.SECONDS)
                        out.write(
                            (
                                "HTTP/1.1 $status\r\n" +
                                "Content-Length: 0\r\n" +
                                "Connection: close\r\n\r\n"
                            ).toByteArray()
                        )
                        out.flush()
                        conn.close()
                    }
                }
            }
        }

        @JvmStatic
        @AfterClass
        fun stopServer() {
            socket.close()
            serverThread.join(1000)
        }

        val DURING_URL: String
            get() = "https://127.0.0.1:${socket.localPort}/notification-action"
    }
}
