import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sis/app/theme.dart';
import 'package:sis/core/failure.dart';
import 'package:sis/features/admin_panels/application/admin_files_controller.dart';
import 'package:sis/features/admin_panels/application/admin_panels_controller.dart';
import 'package:sis/features/admin_panels/data/preview_session.dart';
import 'package:sis/features/admin_panels/data/webview_preview.dart';
import 'package:sis/features/admin_panels/domain/admin_file_entry.dart';
import 'package:sis/features/admin_panels/domain/admin_item.dart';
import 'package:sis/features/admin_panels/domain/preview_viewer.dart';
import 'package:sis/features/admin_panels/presentation/admin_preview_page.dart';
import 'package:sis/features/chat/application/chat_controllers.dart';
import 'package:sis/l10n/app_localizations.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../test/features/admin_panels/application/admin_fakes.dart';
import '../test/features/admin_panels/application/admin_file_fakes.dart';
import '../test/support/file_fakes.dart';

// Runs only on the iOS simulator (.github/workflows/web-page-on-iphone.yml): the real viewer opens a packed web sample; the page itself and pictures of the simulator screen say whether it is drawn.

const sampleZip = String.fromEnvironment('SAMPLE_ZIP');
const shotsDir = String.fromEnvironment('SHOTS_DIR');

const bridge = '11111111-2222-4333-8444-555555555555';

AdminItem previewItem(String id) => AdminItem(
  id: id,
  kind: 'file',
  seq: 1,
  removed: false,
  fields: {
    ...testPointer(name: 'sample.zip', mime: 'application/zip').toJson(),
    'view': 'preview',
    'mock': 1,
    'mockName': 'Sample page',
    'kind': 'file',
    'v': 1,
  },
);

/// The viewer as it would be with the plugin's default touch setting.
class _DefaultTouch extends WebKitWebViewPlatform {
  @override
  WebKitWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => WebKitWebViewWidget(
    PlatformWebViewWidgetCreationParams(
      controller: params.controller,
      layoutDirection: params.layoutDirection,
      gestureRecognizers: params.gestureRecognizers,
    ),
  );
}

class _Host {
  _Host() {
    container = ProviderContainer(
      overrides: [
        adminPanelsRepositoryProvider.overrideWithValue(repo),
        adminUnlockProvider.overrideWithValue(FakeAdminUnlock()),
        adminSnapshotStoreProvider.overrideWithValue(FakeAdminSnapshotStore()),
        adminClockProvider.overrideWithValue(
          () => DateTime.fromMillisecondsSinceEpoch(
            testNowSeconds * 1000,
            isUtc: true,
          ),
        ),
        adminFileTransferProvider.overrideWithValue(transfer),
        adminFileStoreProvider.overrideWithValue(MemoryAdminFileStore()),
        deviceFilesProvider.overrideWithValue(devices),
        previewOpenerProvider.overrideWithValue((p) async {
          try {
            final h = await PreviewSession.open(p);
            handle = h;
            return h;
          } catch (e) {
            say('open failed: $e');
            rethrow;
          }
        }),
        previewViewProvider.overrideWithValue(webViewPreview),
      ],
    );
    container.listen(adminPanelsProvider, (_, _) {});
    container.listen(adminFilesProvider, (_, _) {});
  }

  final repo = FakeAdminRepository();
  final transfer = FakeAdminFileTransfer();
  final devices = DeviceFilesFake();
  late final ProviderContainer container;
  AdminFilesController get ctrl => container.read(adminFilesProvider.notifier);
  PreviewHandle? handle;

  Future<void> seedBridge() async {
    final dash = AdminItem(
      id: 'dashboard',
      kind: 'dashboard',
      seq: 1,
      removed: false,
      fields: {'working': [], 'sessions': [], 'bridge_uid': bridge},
    );
    repo.fetchQueue = [
      [
        snapRow(1, 1, cursor: 5, items: [dash]),
      ],
    ];
    await container.read(adminPanelsProvider.notifier).open('r');
    await container.read(adminPanelsProvider.notifier).refresh();
  }
}

Future<bool> refused(int port) async {
  try {
    final socket = await Socket.connect(
      InternetAddress.loopbackIPv4,
      port,
      timeout: const Duration(seconds: 1),
    );
    socket.destroy();
    return false;
  } on SocketException {
    return true;
  }
}

Future<bool> until(
  WidgetTester tester,
  Duration limit,
  Future<bool> Function() ok,
) async {
  final sw = Stopwatch()..start();
  while (sw.elapsed < limit) {
    if (await ok()) return true;
    await tester.pump(const Duration(milliseconds: 200));
  }
  return false;
}

Future<String> js(WidgetTester tester, String code) async {
  try {
    final controller = tester
        .widget<WebViewWidget>(find.byType(WebViewWidget))
        .platform
        .params
        .controller;
    return '${await controller.runJavaScriptReturningResult('String(($code))')}';
  } catch (e) {
    return 'error: $e';
  }
}

/// Asks the tapper (fixtures/real_taps) for real screen touch [n]: two numbers tap, four swipe.
Future<bool> touch(WidgetTester tester, int n, List<Offset> points) async {
  final part = File('$shotsDir/touch-$n.part');
  await part.writeAsString(points.map((p) => '${p.dx} ${p.dy}').join(' '));
  await part.rename('$shotsDir/touch-$n.do');
  return until(
    tester,
    const Duration(seconds: 75),
    () => File('$shotsDir/touch-$n.done').exists(),
  );
}

// What the page itself hears; "made up" = sent by a script, not by a finger.
const listenJs = '''(() => {
  window.__e = [];
  for (const t of ['touchstart', 'touchend', 'touchcancel', 'pointerdown', 'pointerup', 'pointercancel', 'click']) {
    addEventListener(t, (e) => window.__e.push(t + (e.isTrusted ? '' : ' (made up)')), {capture: true, passive: true});
  }
  return 'listening';
})()''';
const heardJs = "window.__e.splice(0).join(', ') || 'nothing'";

Future<ui.Color> shot(WidgetTester tester, String name) async {
  final want = '$shotsDir/$name.want';
  await File(want).create();
  final png = '$shotsDir/$name.png';
  final exists = await until(
    tester,
    const Duration(seconds: 60),
    () async => File(png).exists(),
  );
  if (!exists) fail('no picture $name');
  final bytes = await File(png).readAsBytes();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final x = image.width ~/ 2;
  final y = image.height * 3 ~/ 4;
  final offset = (y * image.width + x) * 4;
  final r = data.getUint8(offset);
  final g = data.getUint8(offset + 1);
  final b = data.getUint8(offset + 2);
  return ui.Color.fromARGB(255, r, g, b);
}

void say(String line) {
  // ignore: avoid_print
  print('WEB-CHECK $line');
}

Future<void> facts(WidgetTester tester) async {
  await js(
    tester,
    """(window.__w = 'waiting', WebAssembly.compile(new Uint8Array([0,97,115,109,1,0,0,0])).then(function () { window.__w = 'yes'; }, function (e) { window.__w = '' + e; }), 1)""",
  );
  await tester.pump(const Duration(seconds: 1));
  say('browser: ${await js(tester, 'navigator.userAgent')}');
  say('webassembly: ${await js(tester, 'window.__w')}');
  say(
    'webgl2: ${await js(tester, "!!document.createElement('canvas').getContext('webgl2')")}',
  );
  say('title: ${await js(tester, 'document.title')}');
}

// Never the exact middle: Flutter web on a phone takes a tap there for a screen reader's and keeps it.
const tapJs = '''(() => {
  const el = document.querySelector('flutter-view');
  if (!el) return 'no flutter-view';
  el.dispatchEvent(new PointerEvent('pointerdown', {bubbles: true, cancelable: true, composed: true, pointerId: 1, pointerType: 'touch', isPrimary: true, button: 0, buttons: 1, clientX: innerWidth * 0.3, clientY: innerHeight * 0.3}));
  el.dispatchEvent(new PointerEvent('pointerup', {bubbles: true, cancelable: true, composed: true, pointerId: 1, pointerType: 'touch', isPrimary: true, button: 0, buttons: 0, clientX: innerWidth * 0.3, clientY: innerHeight * 0.3}));
  return 'sent';
})()''';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Without this the test binding drops every real touch, also the ones on their way to the web view.
  binding.shouldPropagateDevicePointerEvents = true;
  // iOS asks Flutter whether a touch is for the web view. The test binding's TestPlatformDispatcher loses the answer (GestureBinding's onHitTest), so iOS would keep every touch from the page. This is a copy of GestureBinding._handleHitTest, Flutter 3.47.2.
  final dispatcher = ui.PlatformDispatcher.instance;
  final answered = dispatcher.onHitTest != null;
  final answers = <bool>[];
  dispatcher.onHitTest = (request) {
    final result = HitTestResult();
    binding.hitTestInView(result, request.offset, request.view.viewId);
    final forPage = result.path.any((e) => e.target is NativeHitTestTarget);
    answers.add(forPage);
    return ui.HitTestResponse(hasPlatformView: forPage);
  };
  String told() {
    final line =
        'iOS asked ${answers.length}, for the page ${answers.where((a) => a).length}';
    answers.clear();
    return line;
  }

  testWidgets('a packed web page opens, answers a tap and closes', (
    tester,
  ) async {
    say('started');
    say('iOS: ${Platform.operatingSystemVersion}');
    say('touch question answered without the test\'s help: $answered');
    expect(sampleZip, isNotEmpty);
    expect(shotsDir, isNotEmpty);
    if (!File(sampleZip).existsSync()) {
      fail(
        'no packed sample at $sampleZip: the step "Build and pack the sample page" in web-page-on-iphone.yml makes it',
      );
    }

    final support = await getApplicationSupportDirectory();
    final inDir = Directory('${support.path}/admin_files/in');
    await inDir.create(recursive: true);
    await File(sampleZip).copy('${inDir.path}/sample.zip');

    final host = _Host();
    addTearDown(host.container.dispose);
    host.transfer.receiveResult = Ok('${inDir.path}/sample.zip');
    await host.seedBridge();
    await host.ctrl.ingest([previewItem('f1')], bridgeUid: bridge);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: host.container,
        child: MaterialApp(
          theme: sisTheme(Brightness.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: Text('below')),
        ),
      ),
    );
    // The tapper's own app comes to the front for a moment when it starts, and the preview closes in the background: wait first. No pump: no frames run in the background.
    final ready = File('$shotsDir/tapper.ready');
    final sw = Stopwatch()..start();
    while (sw.elapsed < const Duration(seconds: 150) &&
        !(ready.existsSync() &&
            binding.lifecycleState == AppLifecycleState.resumed)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final inTime =
        ready.existsSync() &&
        binding.lifecycleState == AppLifecycleState.resumed;
    say('tapper ready in time: $inTime, app: ${binding.lifecycleState?.name}');
    var appHeard = 0;
    void count(PointerEvent e) {
      if (e is PointerDownEvent) appHeard++;
    }

    binding.pointerRouter.addGlobalRoute(count);
    addTearDown(() => binding.pointerRouter.removeGlobalRoute(count));
    Future<bool> openPage() async {
      unawaited(showAdminPreview(tester.element(find.text('below')), 'f1'));
      return until(
        tester,
        const Duration(seconds: 90),
        () async =>
            find.byType(WebViewWidget).evaluate().isNotEmpty &&
            await js(tester, 'document.title') == 'page-one',
      );
    }

    final shown = await openPage();
    if (find.byType(WebViewWidget).evaluate().isNotEmpty) {
      await facts(tester);
    }
    say(
      'web view on screen: ${find.byType(WebViewWidget).evaluate().isNotEmpty}',
    );
    say('first page title: $shown');

    await tester.pump(const Duration(seconds: 2));
    final first = await shot(tester, 'first');
    final firstDrawn = first.b > first.r + 0.25 && first.b > first.g + 0.15;
    say('first page drawn: $firstDrawn');

    say('listen: ${await js(tester, listenJs)}');
    final page = tester.getRect(find.byType(WebViewWidget));
    final spot = Offset(
      page.left + page.width * 0.3,
      page.top + page.height * 0.3,
    );
    final tapped = await touch(tester, 1, [spot]);
    final changed = await until(
      tester,
      const Duration(seconds: 20),
      () async => await js(tester, 'document.title') == 'page-two',
    );
    say(
      'real tap: ${tapped ? 'done' : 'NOT made'}; app heard $appHeard; ${told()}; page heard ${await js(tester, heardJs)}',
    );
    await tester.pump(const Duration(seconds: 2));
    final second = await shot(tester, 'second');
    final secondDrawn =
        second.g > second.r + 0.25 && second.g > second.b + 0.15;
    say('real tap changed the page: $changed');
    say('second page drawn: $secondDrawn');
    if (!changed) {
      say('made-up tap: ${await js(tester, tapJs)}');
      final madeUpChanged = await until(
        tester,
        const Duration(seconds: 10),
        () async => await js(tester, 'document.title') == 'page-two',
      );
      say(
        'made-up tap changed the page: $madeUpChanged; page heard ${await js(tester, heardJs)}',
      );
    }
    // Something above the page: a sheet's button, then the dimmed part (which closes the sheet).
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    var buttonHeard = 0;
    unawaited(
      showModalBottomSheet<void>(
        context: tester.element(find.byType(WebViewWidget)),
        builder: (_) => SizedBox(
          height: page.height * 0.4,
          width: double.infinity,
          child: Center(
            child: TextButton(
              onPressed: () => buttonHeard++,
              child: const Text('above the page'),
            ),
          ),
        ),
      ),
    );
    await settle();
    final above = find.text('above the page');
    told();
    await js(tester, heardJs); // Forget late events of the first tap.
    final buttonTapped = await touch(tester, 2, [tester.getCenter(above)]);
    await settle();
    final underButton = await js(tester, heardJs);
    say(
      'real tap on a button above the page: ${buttonTapped ? 'done' : 'NOT made'}; button heard $buttonHeard; ${told()}; page heard $underButton',
    );
    final dimTapped = await touch(tester, 3, [spot]);
    await settle();
    final underDim = await js(tester, heardJs);
    final sheetGone = above.evaluate().isEmpty;
    say(
      'real tap on the dimmed page: ${dimTapped ? 'done' : 'NOT made'}; sheet closed: $sheetGone; ${told()}; page heard $underDim',
    );
    if (!sheetGone) {
      Navigator.of(tester.element(above)).pop();
      await settle();
    }

    appHeard = 0;
    final swiped = await touch(tester, 4, [
      Offset(page.center.dx, page.top + page.height * 0.8),
      Offset(page.center.dx, page.top + page.height * 0.2),
    ]);
    final scrolled = await until(
      tester,
      const Duration(seconds: 10),
      () async => await js(tester, 'document.title') == 'page-two-scrolled',
    );
    say(
      'real swipe: ${swiped ? 'done' : 'NOT made'}; app heard $appHeard; ${told()}; page heard ${await js(tester, heardJs)}',
    );
    await tester.pump(const Duration(seconds: 2));
    final third = await shot(tester, 'scrolled');
    final thirdDrawn = third.r > third.g + 0.25 && third.b > third.g + 0.25;
    say('real swipe scrolled the page: $scrolled');
    say('scrolled page drawn: $thirdDrawn');

    final close = find
        .descendant(of: find.byType(AppBar), matching: find.byType(TextButton))
        .first;
    Future<bool> gone(Duration limit) => until(
      tester,
      limit,
      () async =>
          find.byType(WebViewWidget).evaluate().isEmpty &&
          find.text('below').evaluate().isNotEmpty &&
          host.handle != null &&
          await refused(host.handle!.entryUri.port),
    );
    appHeard = 0;
    final closeTapped = await touch(tester, 5, [tester.getCenter(close)]);
    final closed = await gone(const Duration(seconds: 10));
    say(
      'real tap on Close: ${closeTapped ? 'done' : 'NOT made'}; app heard $appHeard; closed: $closed',
    );
    await shot(tester, 'after-close');
    if (!closed && close.evaluate().isNotEmpty) {
      await tester.tap(close);
      say(
        'closed by the test\'s own tap: ${await gone(const Duration(seconds: 10))}',
      );
    }

    // For information, never judged: the same page with the plugin's default touch setting.
    if (find.byType(WebViewWidget).evaluate().isEmpty) {
      final own = WebViewPlatform.instance!;
      WebViewPlatform.instance = _DefaultTouch();
      final reopened = await openPage();
      await settle();
      if (reopened) {
        await js(tester, listenJs);
        told();
        final oldTapped = await touch(tester, 6, [spot]);
        final oldChanged = await until(
          tester,
          const Duration(seconds: 10),
          () async => await js(tester, 'document.title') == 'page-two',
        );
        say(
          'default setting, real tap: ${oldTapped ? 'done' : 'NOT made'}; ${told()}; page heard ${await js(tester, heardJs)}; page changed: $oldChanged',
        );
        await settle();
        final oldSwiped = await touch(tester, 7, [
          Offset(page.center.dx, page.top + page.height * 0.8),
          Offset(page.center.dx, page.top + page.height * 0.2),
        ]);
        final oldScrolled = await until(
          tester,
          const Duration(seconds: 10),
          () async => await js(tester, 'document.title') == 'page-two-scrolled',
        );
        say(
          'default setting, real swipe: ${oldSwiped ? 'done' : 'NOT made'}; ${told()}; page heard ${await js(tester, heardJs)}; page scrolled: $oldScrolled',
        );
      } else {
        say('default setting: the page did not open again');
      }
      if (close.evaluate().isNotEmpty) await tester.tap(close);
      await gone(const Duration(seconds: 10));
      WebViewPlatform.instance = own;
    }

    final view = Directory('${support.path}/admin_files/view');
    final filesGone = !view.existsSync() || view.listSync().isEmpty;
    say('files deleted: $filesGone');

    // Judged last, so that one run answers every question.
    expect(
      inTime,
      isTrue,
      reason: 'no answer: the tapper was not ready in time',
    );
    expect(shown, isTrue, reason: 'the page never said page-one');
    expect(firstDrawn, isTrue, reason: 'first page not drawn, colour $first');
    expect(tapped, isTrue, reason: 'no answer: the real tap was not made');
    expect(changed, isTrue, reason: 'the real tap did not change the page');
    expect(
      secondDrawn,
      isTrue,
      reason: 'second page not drawn, colour $second',
    );
    expect(
      buttonTapped && dimTapped,
      isTrue,
      reason: 'no answer: the real taps above the page were not made',
    );
    expect(buttonHeard, 1, reason: 'the button above the page');
    expect(sheetGone, isTrue, reason: 'the tap on the dimmed page');
    expect(
      [underButton, underDim],
      everyElement('nothing'),
      reason: 'a tap above the page reached the page',
    );
    expect(swiped, isTrue, reason: 'no answer: the real swipe was not made');
    expect(scrolled, isTrue, reason: 'the real swipe did not scroll the page');
    expect(
      thirdDrawn,
      isTrue,
      reason: 'scrolled page not drawn, colour $third',
    );
    expect(
      closeTapped,
      isTrue,
      reason: 'no answer: the real tap on Close was not made',
    );
    expect(
      closed,
      isTrue,
      reason: 'the real tap on Close did not close the viewer',
    );
    expect(filesGone, isTrue, reason: 'unpacked files left behind');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
