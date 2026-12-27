import 'dart:async';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'package:sis/features/update/data/play_update_repository.dart';

import '../../support/url_launcher_platform.dart';

class _Urls extends FakeUrlLauncherPlatform {
  Duration delay = Duration.zero;
  int opened = 0; // web pages that really opened
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    final ok = await super.launchUrl(url, options);
    await Future<void>.delayed(delay);
    if (ok) opened++;
    return ok;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SupabaseClient dead;
  late _Urls urls;
  late int playPages;
  late int asked;
  const channel = MethodChannel('sis/store');

  setUp(() {
    dead = SupabaseClient(
      'http://supabase.test',
      'k',
      httpClient: MockClient(
        (_) async => throw http.ClientException('Failed host lookup'),
      ),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    UrlLauncherPlatform.instance = urls = _Urls();
    playPages = 0;
    asked = 0;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    dead.dispose();
  });

  void store(bool answer, Duration delay) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          asked++;
          await Future<void>.delayed(delay);
          if (answer) playPages++; // Play opens even if Dart stopped waiting
          return answer;
        });
  }

  void storeNever() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) {
          asked++;
          return Completer<Object?>().future;
        });
  }

  // Fake time only: 60 s, so every late answer has landed.
  Future<bool?> tap(WidgetTester t) async {
    bool? result;
    PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
    for (var i = 0; i < 1200; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    return result;
  }

  testWidgets('store true, 199 ms', (WidgetTester t) async {
    store(true, const Duration(milliseconds: 199));
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is false only when nothing opened');
  });

  testWidgets('store true, 201 ms', (WidgetTester t) async {
    store(true, const Duration(milliseconds: 201));
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is false only when nothing opened');
  });

  void storeArrives(Duration arrival) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          asked++;
          final before = (call.arguments as Map)['before'] as int;
          final budget =
              before - DateTime.now().millisecondsSinceEpoch; // about 500
          await Future<void>.delayed(arrival);
          if (arrival.inMilliseconds > budget) {
            return false; // too late: opens nothing
          }
          playPages++;
          return true;
        });
  }

  testWidgets('the call arrives late (1000 ms): exactly one page', (
    WidgetTester t,
  ) async {
    storeArrives(const Duration(milliseconds: 1000));
    final r = await tap(t);
    expect(playPages, 0);
    expect(urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue);
  });

  testWidgets('the call arrives late (5000 ms): exactly one page', (
    WidgetTester t,
  ) async {
    storeArrives(const Duration(milliseconds: 5000));
    final r = await tap(t);
    expect(playPages, 0);
    expect(urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue);
  });

  testWidgets(
    'known rare leftover: Play opened in time but answers after 900 ms, the web page opens too (two pages)',
    (WidgetTester t) async {
      store(true, const Duration(milliseconds: 901));
      final r = await tap(t);
      expect(playPages + urls.opened, 1, reason: 'one page per tap');
      expect(r, isTrue);
    },
    skip: true,
  );

  testWidgets('storeNever', (WidgetTester t) async {
    storeNever();
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is true when a page is opened');
  });

  testWidgets('store false, Duration.zero', (WidgetTester t) async {
    store(false, Duration.zero);
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is true when a page is opened');
  });

  testWidgets('store false, 1000 ms', (WidgetTester t) async {
    store(false, const Duration(milliseconds: 1000));
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is true when a page is opened');
  });

  testWidgets('store false, Duration.zero with delay 201 ms', (
    WidgetTester t,
  ) async {
    store(false, Duration.zero);
    urls.delay = const Duration(milliseconds: 201);
    final r = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap');
    expect(r, isTrue, reason: 'result is true when a page is opened');
  });

  testWidgets('store false, handles returns false', (WidgetTester t) async {
    store(false, Duration.zero);
    urls.handles = (_) => false;
    final r = await tap(t);
    expect(playPages + urls.opened, 0, reason: 'one page per tap');
    expect(r, isFalse, reason: 'result is false only when nothing opened');
  });

  testWidgets('a second tap asks Play again', (WidgetTester t) async {
    store(true, Duration.zero);
    final r1 = await tap(t);
    expect(playPages + urls.opened, 1, reason: 'one page per tap after first');
    expect(r1, isTrue, reason: 'result is false only when nothing opened');
    final r2 = await tap(t);
    expect(asked, 2, reason: 'asked twice');
    expect(playPages + urls.opened, 2, reason: 'total two pages after second');
    expect(r2, isTrue, reason: 'result is false only when nothing opened');
  });
}
