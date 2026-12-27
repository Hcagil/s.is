import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import 'preview_session.dart';

// The native side wraps the Android web view so a dead renderer is reported.
const _guardChannel = MethodChannel('sis/preview_guard');

/// The marks the page hands over, or null. [url] is untrusted: only the exact
/// address `<entry origin>/<token>/_sis/marks/<subject>/<marks>` is read.
({int subject, String marks})? previewMarksOf(Uri entryUri, String url) {
  if (url.length > 400) return null;
  final prefix = RegExp.escape(
    'http://127.0.0.1:${entryUri.port}/${entryUri.pathSegments.first}/_sis/marks/',
  );
  final match = RegExp('^$prefix${r'([1-9][0-9]?)/([rw-]{1,200})$'}')
      .firstMatch(url);
  if (match == null) return null;
  return (subject: int.parse(match[1]!), marks: match[2]!);
}

/// A WebView that loads ONE local preview page and nothing else.
Widget webViewPreview(
  Uri entryUri, {
  void Function(int subject, String marks)? onMarks,
}) => _PreviewWebView(
  key: ValueKey(entryUri),
  entryUri: entryUri,
  onMarks: onMarks,
);

/// Which touches Flutter may hold back from the preview; null: the web view has
/// no such setting (Android).
/// iOS 26: with the default setting a web view can stop hearing touches (flutter#175099, #191267).
UiKitViewGestureBlockingPolicy? previewTouchPolicy({required bool iPhone}) =>
    iPhone ? .doNotBlockGesture : null;

/// Sandboxed web view for a single local preview.
class _PreviewWebView extends StatefulWidget {
  /// Creates the widget with the given entry URI.
  const _PreviewWebView({super.key, required this.entryUri, this.onMarks});

  /// The local entry URI to load.
  final Uri entryUri;

  /// Gets the marks of one subject; null: nothing is read from the page.
  final void Function(int subject, String marks)? onMarks;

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

    // Sandboxed WebView settings: no JavaScript channel. The only app
    // data in is what the caller puts after # (the owner's own marks).
    _controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF000000))
      // Chromium would log console lines with the token URL to logcat.
      ..setOnConsoleMessage((_) {});
    final delegated = _controller.setNavigationDelegate(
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

    unawaited(_load(delegated));
  }

  /// Loads the page; on Android only after the crash guard is on the web view.
  Future<void> _load(Future<void> delegated) async {
    final platform = _controller.platform;
    if (platform is AndroidWebViewController) {
      await delegated;
      _guardChannel.setMethodCallHandler((call) async {
        if (call.method == 'gone') PreviewSession.viewerFailed();
      });
      try {
        await _guardChannel.invokeMethod<bool>(
          'guard',
          platform.webViewIdentifier,
        );
      } on MissingPluginException {
        // No guard on this build: the page still opens.
      }
    }
    if (mounted) await _controller.loadRequest(widget.entryUri);
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    // The page is untrusted: a huge address is not even parsed.
    // Our own start address carries all marks and may be longer.
    if (request.url.length > 2048 && request.url != '${widget.entryUri}') {
      return NavigationDecision.prevent;
    }
    final uri = Uri.tryParse(request.url);
    if (uri != null &&
        uri.scheme == 'http' &&
        uri.host == '127.0.0.1' &&
        uri.port == widget.entryUri.port &&
        uri.path.startsWith('/${widget.entryUri.pathSegments.first}/')) {
      // Never loaded: the page's way to hand over its marks.
      if (uri.path.startsWith('/${widget.entryUri.pathSegments.first}/_sis')) {
        final found = previewMarksOf(widget.entryUri, request.url);
        if (found != null && request.isMainFrame) {
          widget.onMarks?.call(found.subject, found.marks);
        }
        return NavigationDecision.prevent;
      }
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
