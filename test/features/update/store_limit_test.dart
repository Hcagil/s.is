// test/features/update/store_limit_test.dart
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:sis/features/update/data/play_update_repository.dart';

import '../../support/url_launcher_platform.dart';

class _SlowUrls extends FakeUrlLauncherPlatform {
  Duration delay = Duration.zero;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    final r = await super.launchUrl(url, options);
    await Future<void>.delayed(delay);
    return r;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SupabaseClient dead;
  late _SlowUrls urls;

  setUp(() {
    dead = SupabaseClient(
      'http://supabase.test',
      'k',
      httpClient: MockClient(
        (_) async => throw http.ClientException('Failed host lookup'),
      ),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    UrlLauncherPlatform.instance = urls = _SlowUrls();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('sis/store'), null);
    dead.dispose();
  });

  var playPages = 0;

  void native(Duration arrival, {Duration answer = Duration.zero}) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('sis/store'), (
          call,
        ) async {
          final left = (call.arguments as Map)['before'] as int;
          final budget = left - DateTime.now().millisecondsSinceEpoch;
          await Future<void>.delayed(arrival);
          if (arrival.inMilliseconds > budget) return false;
          playPages++;
          await Future<void>.delayed(answer);
          return true;
        });
  }

  group('PlayUpdateRepository.openStoreListing time limits', () {
    testWidgets('call arrives at 400 ms (inside 500): Play only', (t) async {
      playPages = 0;
      native(const Duration(milliseconds: 400));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(playPages, 1);
      expect(urls.launches.isEmpty, true);
      expect(result, true);
    });

    testWidgets('call arrives at 600 ms (outside 500): web page only', (
      t,
    ) async {
      playPages = 0;
      native(const Duration(milliseconds: 600));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(playPages, 0);
      expect(urls.launches, hasLength(1));
      expect(result, true);
    });

    testWidgets('Play answers at 899 ms (inside 900): Play only', (t) async {
      playPages = 0;
      native(Duration.zero, answer: const Duration(milliseconds: 899));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(playPages, 1);
      expect(urls.launches.isEmpty, true);
      expect(result, true);
    });

    testWidgets('opened in time, answer at 201 ms: one page', (t) async {
      playPages = 0;
      native(Duration.zero, answer: const Duration(milliseconds: 201));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(playPages, 1);
      expect(urls.launches.isEmpty, true);
      expect(result, true);
    });

    testWidgets('no Play, web answers at 201 ms: true', (t) async {
      playPages = 0;
      native(const Duration(milliseconds: 600));
      urls.delay = const Duration(milliseconds: 201);
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 400; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(playPages, 0);
      expect(urls.launches, hasLength(1));
      expect(result, true);
    });
  });
}
