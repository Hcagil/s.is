import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

/// A WebView that loads ONE local preview page and nothing else.
Widget webViewPreview(Uri entryUri) =>
    _PreviewWebView(key: ValueKey(entryUri), entryUri: entryUri);

/// Which touches Flutter may hold back from the preview; null: the web view has
/// no such setting (Android).
/// iOS 26: with the default setting a web view can stop hearing touches (flutter#175099, #191267).
UiKitViewGestureBlockingPolicy? previewTouchPolicy({required bool iPhone}) =>
    iPhone ? .doNotBlockGesture : null;

/// Sandboxed web view for a single local preview.
class _PreviewWebView extends StatefulWidget {
  /// Creates the widget with the given entry URI.
  const _PreviewWebView({super.key, required this.entryUri});

  /// The local entry URI to load.
  final Uri entryUri;

  @override
  State<_PreviewWebView> createState() => _PreviewWebViewState();
}

class _PreviewWebViewState extends State<_PreviewWebView> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();

    _controller = WebViewController.fromPlatformCreationParams(
      const PlatformWebViewControllerCreationParams(),
      onPermissionRequest: (request) => request.deny(),
    );

    // Sandboxed WebView settings: no JavaScript channel, no app data in.
    _controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      // Chromium would log console lines with the token URL to logcat.
      ..setOnConsoleMessage((_) {})
      ..setNavigationDelegate(
        NavigationDelegate(onNavigationRequest: _onNavigation),
      );

    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      platform.setAllowFileAccess(false);
      platform.setAllowContentAccess(false);
      platform.setGeolocationEnabled(false);
      platform.setMixedContentMode(MixedContentMode.neverAllow);
      platform.setOnShowFileSelector((_) async => <String>[]);
      unawaited(AndroidWebViewController.enableDebugging(false));
    }
    if (platform is WebKitWebViewController) {
      platform.setInspectable(false);
      platform.setAllowsLinkPreview(false);
    }

    // Wipe anything a killed app left behind before the first load.
    unawaited(_controller.clearCache());
    unawaited(_controller.clearLocalStorage());
    unawaited(WebViewCookieManager().clearCookies());

    unawaited(_controller.loadRequest(widget.entryUri));
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri != null &&
        uri.scheme == 'http' &&
        uri.host == '127.0.0.1' &&
        uri.port == widget.entryUri.port &&
        uri.path.startsWith('/${widget.entryUri.pathSegments.first}/')) {
      return NavigationDecision.navigate;
    }
    return NavigationDecision.prevent;
  }

  @override
  void dispose() {
    unawaited(_controller.clearCache());
    unawaited(_controller.clearLocalStorage());
    unawaited(WebViewCookieManager().clearCookies());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final platform = _controller.platform;
    final policy = previewTouchPolicy(
      iPhone: platform is WebKitWebViewController,
    );
    if (platform is! WebKitWebViewController || policy == null) {
      return WebViewWidget(controller: _controller);
    }
    return WebViewWidget.fromPlatformCreationParams(
      params: WebKitWebViewWidgetCreationParams(
        controller: platform,
        uiKitGestureBlockingPolicy: policy,
      ),
    );
  }
}
