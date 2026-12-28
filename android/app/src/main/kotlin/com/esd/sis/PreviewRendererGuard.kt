package com.esd.sis

import android.graphics.Bitmap
import android.net.http.SslError
import android.os.Build
import android.os.Message
import android.view.KeyEvent
import android.webkit.ClientCertRequest
import android.webkit.HttpAuthHandler
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi

// A preview's renderer crashing must not kill the app. webview_flutter has no
// onRenderProcessGone, so its client is wrapped: every method it overrides is
// forwarded, and the crash is taken here.
object PreviewRendererGuard {
    fun guard(engine: FlutterEngine, id: Long, gone: () -> Unit): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        val web = WebViewFlutterAndroidExternalApi.getWebView(engine, id) ?: return false
        web.webViewClient = GuardedWebViewClient(web.webViewClient, gone)
        return true
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private class GuardedWebViewClient(
        private val inner: WebViewClient,
        private val gone: () -> Unit,
    ) : WebViewClient() {
        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            gone()
            return true
        }

        override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) =
            inner.onPageStarted(view, url, favicon)

        override fun onPageFinished(view: WebView, url: String) = inner.onPageFinished(view, url)

        override fun onReceivedHttpError(
            view: WebView,
            request: WebResourceRequest,
            errorResponse: WebResourceResponse,
        ) = inner.onReceivedHttpError(view, request, errorResponse)

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) = inner.onReceivedError(view, request, error)

        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
            inner.shouldOverrideUrlLoading(view, request)

        override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) =
            inner.doUpdateVisitedHistory(view, url, isReload)

        override fun onReceivedHttpAuthRequest(
            view: WebView,
            handler: HttpAuthHandler,
            host: String,
            realm: String,
        ) = inner.onReceivedHttpAuthRequest(view, handler, host, realm)

        override fun onFormResubmission(view: WebView, dontResend: Message, resend: Message) =
            inner.onFormResubmission(view, dontResend, resend)

        override fun onLoadResource(view: WebView, url: String) = inner.onLoadResource(view, url)

        override fun onPageCommitVisible(view: WebView, url: String) =
            inner.onPageCommitVisible(view, url)

        override fun onReceivedClientCertRequest(view: WebView, request: ClientCertRequest) =
            inner.onReceivedClientCertRequest(view, request)

        override fun onReceivedLoginRequest(
            view: WebView,
            realm: String,
            account: String?,
            args: String,
        ) = inner.onReceivedLoginRequest(view, realm, account, args)

        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) =
            inner.onReceivedSslError(view, handler, error)

        override fun onScaleChanged(view: WebView, oldScale: Float, newScale: Float) =
            inner.onScaleChanged(view, oldScale, newScale)

        override fun onUnhandledKeyEvent(view: WebView, event: KeyEvent) =
            inner.onUnhandledKeyEvent(view, event)
    }
}
