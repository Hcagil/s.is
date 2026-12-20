// The sandboxed web view that previews an admin panel (webview_flutter 4.14.1), run
// against a fake web view platform: the platform interface is the boundary,
// so the fake answers exactly what the plugin's own platform side would
// hand to the app (navigation requests, HTTP errors, load errors, permission
// requests) and records every setting the app applies.
//
// Needs a device (not reachable through the platform interface): the
// Android-only settings (file/content access off, mixed content never,
// geolocation off) and the iOS WebKit creation parameters, actual playback,
// and that clearing web data really empties the store.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sis/features/admin_panels/data/webview_preview.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

/// Every call the app made on the platform side, in order.
final log = <String>[];
final loads = <LoadRequestParams>[];
Nav? nav;
void Function(PlatformWebViewPermissionRequest)? permissionHandler;

class _Platform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _Controller(params);
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => nav = Nav(params);
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _Widget(params);
  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) => _Cookies(params);
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();

  Future<void> _rec(String what) async => log.add(what);

  @override
  Future<void> loadRequest(LoadRequestParams params) {
    loads.add(params);
    return _rec('loadRequest ${params.uri}');
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) =>
      _rec('loadHtmlString');
  @override
  Future<void> loadFile(String absoluteFilePath) => _rec('loadFile');
  @override
  Future<void> loadFlutterAsset(String key) => _rec('loadFlutterAsset');
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) =>
      _rec('setJavaScriptMode ${mode.name}');
  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) =>
      _rec('addJavaScriptChannel ${params.name}');
  @override
  Future<void> runJavaScript(String javaScript) => _rec('runJavaScript');
  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async {
    log.add('runJavaScriptReturningResult');
    return '';
  }

  @override
  Future<void> setPlatformNavigationDelegate(PlatformNavigationDelegate h) =>
      _rec('setPlatformNavigationDelegate');
  @override
  Future<void> clearCache() => _rec('clearCache');
  @override
  Future<void> clearLocalStorage() => _rec('clearLocalStorage');
  @override
  Future<void> setOnPlatformPermissionRequest(
    void Function(PlatformWebViewPermissionRequest request) onPermissionRequest,
  ) {
    permissionHandler = onPermissionRequest;
    return _rec('setOnPlatformPermissionRequest');
  }

  @override
  Future<void> setBackgroundColor(Color color) => _rec('setBackgroundColor');
  @override
  Future<void> setUserAgent(String? userAgent) => _rec('setUserAgent');
  @override
  Future<void> enableZoom(bool enabled) => _rec('enableZoom $enabled');
  @override
  Future<void> setOnConsoleMessage(
    void Function(JavaScriptConsoleMessage) onConsoleMessage,
  ) => _rec('setOnConsoleMessage');
  @override
  Future<void> setOverScrollMode(WebViewOverScrollMode mode) =>
      _rec('setOverScrollMode');
  @override
  Future<void> setVerticalScrollBarEnabled(bool enabled) =>
      _rec('setVerticalScrollBarEnabled');
  @override
  Future<void> setHorizontalScrollBarEnabled(bool enabled) =>
      _rec('setHorizontalScrollBarEnabled');
  @override
  bool supportsSetScrollBarsEnabled() => true;
}

class Nav extends PlatformNavigationDelegate {
  Nav(super.params) : super.implementation();
  NavigationRequestCallback? onNavigationRequest;
  HttpResponseErrorCallback? onHttpError;
  WebResourceErrorCallback? onWebResourceError;
  PageEventCallback? onPageFinished;
  PageEventCallback? onPageStarted;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback c) async =>
      onNavigationRequest = c;
  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback c) async =>
      onHttpError = c;
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback c) async =>
      onWebResourceError = c;
  @override
  Future<void> setOnPageFinished(PageEventCallback c) async =>
      onPageFinished = c;
  @override
  Future<void> setOnPageStarted(PageEventCallback c) async => onPageStarted = c;
  @override
  Future<void> setOnProgress(ProgressCallback c) async {}
  @override
  Future<void> setOnUrlChange(UrlChangeCallback c) async {}
  @override
  Future<void> setOnHttpAuthRequest(HttpAuthRequestCallback c) async {}
  @override
  Future<void> setOnSSlAuthError(SslAuthErrorCallback c) async {}
}

class _Widget extends PlatformWebViewWidget {
  _Widget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) =>
      const SizedBox.expand(key: ValueKey('platform-web-view'));
}

class _Cookies extends PlatformWebViewCookieManager {
  _Cookies(super.params) : super.implementation();
  @override
  Future<bool> clearCookies() async {
    log.add('clearCookies');
    return true;
  }

  @override
  Future<void> setCookie(WebViewCookie cookie) async => log.add('setCookie');
}

class _Permission extends PlatformWebViewPermissionRequest {
  _Permission() : super(types: {WebViewPermissionResourceType.camera});
  final answers = <String>[];
  @override
  Future<void> grant() async => answers.add('grant');
  @override
  Future<void> deny() async => answers.add('deny');
}

void main() {
  late Uri entry;

  setUp(() {
    WebViewPlatform.instance = _Platform();
    log.clear();
    loads.clear();
    nav = null;
    permissionHandler = null;
    entry = Uri.parse('http://127.0.0.1:43210/tok123/index.html');
  });

  Future<void> mount(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(home: webViewPreview(entry)));
    await t.pump();
    await t.pump();
  }

  FutureOr<NavigationDecision> go(String url, {required bool main}) =>
      nav!.onNavigationRequest!(NavigationRequest(url: url, isMainFrame: main));

  group('settings', () {
    testWidgets('loads only the entry url, once', (t) async {
      await mount(t);
      expect(loads, hasLength(1));
      expect(loads.single.uri, entry);
      expect(
        log.where(
          (c) =>
              c.startsWith('loadFile') ||
              c.startsWith('loadHtmlString') ||
              c.startsWith('loadFlutterAsset') ||
              c.startsWith('runJavaScript') ||
              c.startsWith('addJavaScriptChannel'),
        ),
        isEmpty,
      );
    });

    testWidgets('JavaScript on, console handler set to a no-op', (t) async {
      await mount(t);
      expect(log, contains('setJavaScriptMode unrestricted'));
      expect(log, contains('setOnConsoleMessage'));
    });

    testWidgets('web data is wiped before the first load', (t) async {
      await mount(t);
      final first = log.indexWhere((c) => c.startsWith('loadRequest'));
      expect(first, isNonNegative);
      for (final wipe in ['clearCache', 'clearLocalStorage', 'clearCookies']) {
        final i = log.indexOf(wipe);
        expect(i, isNonNegative, reason: '$wipe at init');
        expect(i, lessThan(first), reason: '$wipe before the load: $log');
      }
    });

    testWidgets('a permission request is denied', (t) async {
      await mount(t);
      expect(permissionHandler, isNotNull);
      final ask = _Permission();
      permissionHandler!(ask);
      await t.pump();
      expect(ask.answers, ['deny']);
    });

    testWidgets('closing wipes cache, local storage and cookies', (t) async {
      await mount(t);
      log.clear();
      await t.pumpWidget(const MaterialApp(home: SizedBox()));
      await t.pump();
      expect(
        log,
        containsAll(['clearCache', 'clearLocalStorage', 'clearCookies']),
      );
    });
  });

  group('navigation', () {
    testWidgets('pages under the token on our port load', (t) async {
      await mount(t);
      for (final url in [
        'http://127.0.0.1:43210/tok123/index.html',
        'http://127.0.0.1:43210/tok123/main.dart.js',
        'http://127.0.0.1:43210/tok123/assets/x.png',
      ]) {
        expect(await go(url, main: true), NavigationDecision.navigate);
        expect(await go(url, main: false), NavigationDecision.navigate);
      }
    });

    testWidgets('everything else is prevented', (t) async {
      await mount(t);
      final urls = [
        'https://127.0.0.1:43210/tok123/index.html',
        'http://127.0.0.1:43211/tok123/index.html',
        'http://127.0.0.1/tok123/index.html',
        'http://localhost:43210/tok123/index.html',
        'http://127.0.0.1.evil.test:43210/tok123/index.html',
        'http://127.0.0.1:43210@evil.test/tok123/index.html',
        'http://evil.test/tok123/index.html',
        'http://127.0.0.1:43210/tok123x/index.html',
        'http://127.0.0.1:43210/tok12/index.html',
        'http://127.0.0.1:43210/other/index.html',
        'http://127.0.0.1:43210/',
        'http://127.0.0.1:43210/tok123',
        'intent://scan/#Intent;scheme=zxing;end',
        'tel:123',
        'mailto:a@mail.test',
        'javascript:alert(1)',
        'data:text/html,hi',
        'blob:http://127.0.0.1:43210/abc',
        'file:///etc/passwd',
        'about:blank',
        'https://accounts.google.com/gsi/client',
      ];
      for (final url in urls) {
        expect(
          await go(url, main: true),
          NavigationDecision.prevent,
          reason: url,
        );
        expect(
          await go(url, main: false),
          NavigationDecision.prevent,
          reason: url,
        );
      }
    });
  });
}
