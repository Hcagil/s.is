// test/features/update/store_limit_test.dart
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'package:sis/features/update/data/play_update_repository.dart';

import '../../support/url_launcher_platform.dart';

const _packageName = 'com.esd.sis';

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

  void store(bool answer, Duration delay) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('sis/store'), (
          call,
        ) async {
          await Future<void>.delayed(delay);
          return answer;
        });
  }

  group('PlayUpdateRepository.openStoreListing time limits', () {
    testWidgets('store answers true at 199: true, no web page', (t) async {
      store(true, const Duration(milliseconds: 199));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(result, isTrue);
      expect(urls.launches, isEmpty);
    });

    testWidgets('store answers true at 201: the web page opens once', (
      t,
    ) async {
      store(true, const Duration(milliseconds: 201));
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(result, isTrue);
      expect(urls.launches, hasLength(1));
    });

    testWidgets(
      'store answers false late (600): web page opens once, not again',
      (t) async {
        store(false, const Duration(milliseconds: 600));
        bool? result;
        PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
        for (var i = 0; i < 100; i++) {
          await t.pump(const Duration(milliseconds: 10));
        }
        expect(result, isTrue);
        expect(urls.launches, hasLength(1));
      },
    );

    testWidgets('no Play, web answers at 199: true', (t) async {
      store(false, Duration.zero);
      urls.delay = const Duration(milliseconds: 199);
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(result, isTrue);
    });

    testWidgets('no Play, web answers at 201: false', (t) async {
      store(false, Duration.zero);
      urls.delay = const Duration(milliseconds: 201);
      bool? result;
      PlayUpdateRepository(dead).openStoreListing().then((v) => result = v);
      for (var i = 0; i < 100; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      expect(result, isFalse);
      expect(urls.launches, hasLength(1));
    });
  });
}
